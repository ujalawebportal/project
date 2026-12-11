/*
# Term-Wise Syllabus from Book Index

1. New Tables
- `school_term_syllabi`: one saved term-wise syllabus per class + subject. Columns:
  id, class_name, subject_name, terms (jsonb: { "first": string[], "second": string[],
  "final": string[] } — chapter/unit titles per term), source_note (optional book title
  or note), created_by (uuid), created_by_name, created_at, updated_at.
  A UNIQUE index on (class_name, subject_name) makes saving idempotent — re-saving the
  same class + subject replaces the previous syllabus instead of duplicating it.
2. New Functions (both SECURITY DEFINER, search_path locked)
- `term_syllabus_save(p_class_name, p_subject_name, p_terms jsonb, p_source_note)`:
  administrator/office assistant only — upserts the syllabus for one class + subject.
- `term_syllabus_delete(p_id)`: administrator/office assistant only.
3. Security
- RLS enabled.
- SELECT: all authenticated — teachers and student/parent portals read the syllabus
  for their class (read-only).
- No client INSERT/UPDATE/DELETE: writes go only through the two RPCs, which check
  can_manage_diary() (active administrator or office assistant) server-side.
- EXECUTE on both functions granted to authenticated, revoked from PUBLIC and anon.
4. Notes
- Idempotent: IF NOT EXISTS / DROP POLICY IF EXISTS / CREATE OR REPLACE throughout.
- The chapter text arrives already extracted and term-split in the browser (School
  Assistant OCR); the database only stores the final edited result.
*/

-- ───────────────────────── 1. Table ─────────────────────────

CREATE TABLE IF NOT EXISTS public.school_term_syllabi (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  subject_name text NOT NULL,
  terms jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_note text NOT NULL DEFAULT '',
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS school_term_syllabi_class_subject_key
  ON public.school_term_syllabi (class_name, subject_name);

ALTER TABLE public.school_term_syllabi ENABLE ROW LEVEL SECURITY;

-- ───────────────────────── 2. RLS ─────────────────────────

DROP POLICY IF EXISTS "term_syllabi_select_staff_and_portal" ON public.school_term_syllabi;
CREATE POLICY "term_syllabi_select_staff_and_portal" ON public.school_term_syllabi
FOR SELECT TO authenticated
USING (true);

GRANT SELECT ON public.school_term_syllabi TO authenticated;

-- ───────────────────────── 3. Save & delete RPCs ─────────────────────────

CREATE OR REPLACE FUNCTION public.term_syllabus_save(
  p_class_name text,
  p_subject_name text,
  p_terms jsonb,
  p_source_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
  v_clean jsonb;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can save term syllabi';
  END IF;
  IF btrim(coalesce(p_class_name, '')) = '' OR btrim(coalesce(p_subject_name, '')) = '' THEN
    RAISE EXCEPTION 'Choose the class and subject';
  END IF;

  -- Keep only the three term lists, as plain arrays of non-empty chapter titles.
  SELECT jsonb_build_object(
    'first',  coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'first',  '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb),
    'second', coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'second', '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb),
    'final',  coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'final',  '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb)
  ) INTO v_clean;

  INSERT INTO public.school_term_syllabi (
    class_name, subject_name, terms, source_note, created_by, created_by_name, updated_at
  )
  VALUES (
    btrim(p_class_name), btrim(p_subject_name), v_clean,
    coalesce(btrim(coalesce(p_source_note, '')), ''),
    auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), ''),
    now()
  )
  ON CONFLICT (class_name, subject_name) DO UPDATE
  SET terms = v_clean,
      source_note = coalesce(btrim(coalesce(p_source_note, '')), ''),
      updated_at = now()
  RETURNING id INTO v_id;

  RETURN jsonb_build_object('id', v_id);
END $$;

CREATE OR REPLACE FUNCTION public.term_syllabus_delete(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can delete term syllabi';
  END IF;

  DELETE FROM public.school_term_syllabi WHERE id = p_id;
  RETURN jsonb_build_object('deleted', true);
END $$;

REVOKE EXECUTE ON FUNCTION public.term_syllabus_save(text, text, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.term_syllabus_save(text, text, jsonb, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.term_syllabus_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.term_syllabus_delete(uuid) TO authenticated;
