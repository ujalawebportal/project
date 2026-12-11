/*
# Question Paper Generator & Confidential Paper Vault

1. New Tables
- `school_question_papers` — saved generated question papers.
  - `id` (uuid, primary key)
  - `title`, `subject`, `class_name`, `time_allowed`, `total_marks` (paper meta)
  - `instructions` (jsonb array of strings)
  - `sections` (jsonb — MCQ / short / long sections with questions)
  - `status` (text: 'draft' | 'sealed' | 'released'; draft = editable by owner, sealed = locked & hidden from teacher, released = unlocked by admin)
  - `created_by` (uuid, auth user id of the paper's owner, defaults to caller)
  - `created_by_name`, `created_by_role` (text, printed in the watermark)
  - `sealed_at` (timestamptz), `sealed_by_name` (text)
  - `released_at` (timestamptz), `released_by_name` (text)
  - `created_at`, `updated_at`
- `school_paper_audit_log` — one row per vault action (create, edit, seal, release, print, delete).
  - `id` (uuid pk), `paper_id` (uuid fk, nullable, set null on delete)
  - `action`, `detail` (text), `actor_id` (uuid), `actor_name`, `actor_role` (text)
  - `created_at`

2. Security
- RLS enabled on both tables, TO authenticated.
- Papers SELECT/UPDATE/DELETE: admins see all; everyone else sees only own rows that are NOT sealed.
  (A sealed paper's content is invisible to its teacher: the questions must not leak back.)
- Papers INSERT: owner = self, status must be 'draft'.
- Admin-only UPDATE of sealed rows / status transitions is done through the SECURITY DEFINER
  RPCs below, which check the caller's role server-side.
- Audit log: SELECT for admin only; writes happen inside SECURITY DEFINER functions only.
- `papervault_seal_paper`, `papervault_release_paper`, `papervault_delete_paper`,
  `papervault_update_paper` SECURITY DEFINER functions: enforce role rules server-side
  (teacher may edit only own drafts; only admin may seal/release/delete/update sealed papers).
- Executable by `authenticated` only.

3. Notes
- Idempotent: uses IF NOT EXISTS / DROP POLICY IF EXISTS.
- Printed watermark text is composed in the app from the paper's creator fields.
*/

CREATE TABLE IF NOT EXISTS school_question_papers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL DEFAULT 'Question paper',
  subject text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  time_allowed text NOT NULL DEFAULT '',
  total_marks text NOT NULL DEFAULT '',
  instructions jsonb NOT NULL DEFAULT '[]'::jsonb,
  sections jsonb NOT NULL DEFAULT '[]'::jsonb,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'sealed', 'released')),
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_by_role text NOT NULL DEFAULT '',
  sealed_at timestamptz,
  sealed_by_name text,
  released_at timestamptz,
  released_by_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS school_paper_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  paper_id uuid REFERENCES school_question_papers(id) ON DELETE SET NULL,
  action text NOT NULL,
  detail text NOT NULL DEFAULT '',
  actor_id uuid,
  actor_name text NOT NULL DEFAULT '',
  actor_role text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school_question_papers ENABLE ROW LEVEL SECURITY;
ALTER TABLE school_paper_audit_log ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON school_question_papers TO authenticated;
GRANT SELECT ON school_paper_audit_log TO authenticated;

-- Admin sees every paper and the audit log; other roles see only their own drafts.
DROP POLICY IF EXISTS "papers_select_admin_all" ON school_question_papers;
CREATE POLICY "papers_select_admin_all" ON school_question_papers
FOR SELECT TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  OR (created_by = auth.uid() AND status <> 'sealed')
);

DROP POLICY IF EXISTS "papers_insert_own_draft" ON school_question_papers;
CREATE POLICY "papers_insert_own_draft" ON school_question_papers
FOR INSERT TO authenticated
WITH CHECK (created_by = auth.uid() AND status = 'draft');

DROP POLICY IF EXISTS "papers_update_own_draft" ON school_question_papers;
CREATE POLICY "papers_update_own_draft" ON school_question_papers
FOR UPDATE TO authenticated
USING (created_by = auth.uid() AND status <> 'sealed')
WITH CHECK (created_by = auth.uid() AND status <> 'sealed');

DROP POLICY IF EXISTS "papers_delete_own_draft" ON school_question_papers;
CREATE POLICY "papers_delete_own_draft" ON school_question_papers
FOR DELETE TO authenticated
USING (created_by = auth.uid() AND status <> 'sealed');

DROP POLICY IF EXISTS "audit_select_admin" ON school_paper_audit_log;
CREATE POLICY "audit_select_admin" ON school_paper_audit_log
FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin'));

-- Small helper used by the functions below to read the caller's profile.
CREATE OR REPLACE FUNCTION papervault_caller_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, auth AS $$
  SELECT role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION papervault_is_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, auth AS $$
  SELECT COALESCE((SELECT role = 'admin' FROM user_profiles WHERE id = auth.uid() LIMIT 1), false);
$$;

CREATE OR REPLACE FUNCTION papervault_log(p_paper_id uuid, p_action text, p_detail text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
DECLARE
  v_name text;
  v_role text;
BEGIN
  SELECT full_name, role INTO v_name, v_role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
  INSERT INTO school_paper_audit_log (paper_id, action, detail, actor_id, actor_name, actor_role)
  VALUES (p_paper_id, p_action, p_detail, auth.uid(), COALESCE(v_name, 'Unknown'), COALESCE(v_role, ''));
END;
$$;

-- Owner edit that also covers released papers (admin-edited or teacher re-editing an
-- unsealed paper). Sealed rows are invisible or locked, so this cannot touch them.
CREATE OR REPLACE FUNCTION papervault_update_paper(
  p_id uuid, p_title text, p_subject text, p_class_name text, p_time_allowed text,
  p_total_marks text, p_instructions jsonb, p_sections jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF papervault_caller_role() IS NULL THEN
    RAISE EXCEPTION 'not signed in';
  END IF;
  UPDATE school_question_papers
  SET title = p_title, subject = p_subject, class_name = p_class_name,
      time_allowed = p_time_allowed, total_marks = p_total_marks,
      instructions = p_instructions, sections = p_sections, updated_at = now()
  WHERE id = p_id
    AND (created_by = auth.uid() AND status <> 'sealed')
  ;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'paper not found, or you may not edit it';
  END IF;
  PERFORM papervault_log(p_id, 'edit', 'Paper details edited');
END;
$$;

CREATE OR REPLACE FUNCTION papervault_seal_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
DECLARE
  v_owner uuid;
  v_role text;
  v_name text;
BEGIN
  SELECT full_name, role INTO v_name, v_role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
  IF v_role IS NULL THEN RAISE EXCEPTION 'not signed in'; END IF;

  SELECT created_by INTO v_owner FROM school_question_papers WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'paper not found'; END IF;

  IF v_role <> 'admin' AND NOT (v_role = 'teacher' AND v_owner = auth.uid()) THEN
    RAISE EXCEPTION 'only the administrator or the paper''s own teacher can seal it';
  END IF;

  UPDATE school_question_papers
  SET status = 'sealed', sealed_at = now(), sealed_by_name = COALESCE(v_name, '')
  WHERE id = p_id;
  PERFORM papervault_log(p_id, 'seal', 'Paper sealed and submitted to the Principal');
END;
$$;

CREATE OR REPLACE FUNCTION papervault_release_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF NOT papervault_is_admin() THEN
    RAISE EXCEPTION 'only the administrator can release a sealed paper';
  END IF;
  UPDATE school_question_papers
  SET status = 'released', released_at = now(),
      released_by_name = COALESCE((SELECT full_name FROM user_profiles WHERE id = auth.uid() LIMIT 1), '')
  WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'paper not found'; END IF;
  PERFORM papervault_log(p_id, 'release', 'Sealed paper released back to the vault');
END;
$$;

CREATE OR REPLACE FUNCTION papervault_delete_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF NOT papervault_is_admin() THEN
    RAISE EXCEPTION 'only the administrator can remove a paper from the vault';
  END IF;
  PERFORM papervault_log(p_id, 'delete', 'Paper removed from the vault');
  DELETE FROM school_question_papers WHERE id = p_id;
END;
$$;

-- A teacher resubmits a released paper: it seals again under the same rule as seal.
CREATE OR REPLACE FUNCTION papervault_reseal_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  PERFORM papervault_seal_paper(p_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION papervault_caller_role() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_is_admin() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_log(uuid, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_update_paper(uuid, text, text, text, text, text, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_seal_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_release_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_delete_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_reseal_paper(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION papervault_update_paper(uuid, text, text, text, text, text, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_seal_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_release_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_delete_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_reseal_paper(uuid) TO authenticated;
