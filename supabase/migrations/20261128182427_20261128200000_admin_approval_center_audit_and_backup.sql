/*
# Admin Approval Center, Activity Audit Trail and One-Click Data Backup

## What this migration adds

Three things the administrator needs, all served by the database so the browser can
never be the only place a rule lives:

1. An append-only **activity audit log** that records who did what, in which role, when,
   and against which record — plus a logging function any signed-in user may call.
2. A **pending-approvals** reader that gathers every item still waiting for the
   administrator's decision across the six approval queues in one call.
3. A **one-click backup** reader that returns the whole school dataset as one JSON
   document, for the administrator to download.

## 1. New table: `school_audit_logs`

An append-only record of every meaningful action taken in the app.

| Column | Meaning |
| --- | --- |
| `id` | Primary key. |
| `actor_id` | The signed-in account that acted (`auth.uid()`). |
| `actor_name` | That account's full name, copied at the time of the action. |
| `actor_role` | That account's role, copied at the time of the action. |
| `action` | Short verb phrase, e.g. `Fee payment collected`, `Live class approved`. |
| `category` | Grouping used by the filters: `admission`, `fee`, `approval`, `print`, `account`, `system`. |
| `entity_type` | The kind of record touched, e.g. `school_students`, `school_fee_payments`. |
| `entity_id` | The id of that record, where there is one. |
| `entity_label` | Human-readable description of the record (a student's name, a voucher number). |
| `student_id` | The student the action concerns, where there is one, so a student's history can be read back. |
| `details` | Free-form JSON with the specifics (amounts, previous and new values, remarks). |
| `created_at` | When it happened. |

Indexes are added on the time, the actor, the category and the action so the audit
screen stays quick as the log grows.

## 2. New function: `log_audit_event(...)`

Called by the app after an action succeeds. The actor's name and role are read from the
signed-in account inside the function, never passed in from the browser, so a user cannot
write an entry that claims to be someone else.

## 3. New function: `fetch_pending_approvals()`

Returns one JSON document holding the six queues and their counts:

- `concessions` — students with a fee concession still awaiting a decision.
- `gate_passes` — half-day gate passes with `approval_status = 'pending'`.
- `live_classes` — online classes with `status = 'pending'`.
- `gallery` — shared photos and videos with `status = 'pending'`.
- `withdrawals` — students who have left, listed so their leaving certificate (SLC) can
  be checked and a mistaken withdrawal undone.
- `certificates` — issued certificates with `approval_status = 'pending'`.

Administrators only.

## 4. New function: `fetch_audit_logs(...)`

Returns filtered audit rows plus the distinct list of people and roles seen in the log, so
the screen's filter dropdowns are always populated from real data. Administrators only.

## 5. New function: `backup_school_data()`

Returns every table in the `public` schema as one JSON document, with a timestamp and the
name of the administrator who took the copy. Administrators only. The table list is read
from the catalogue at run time, so a table added later is included automatically.

## Security

- `school_audit_logs` has row level security enabled. There is a **read** policy for
  administrators only and **no insert, update or delete policy at all**: rows are written
  solely by `log_audit_event()`, which runs as its owner, and can never be edited or
  erased from the app. `SELECT` is granted to `authenticated` (the row policy narrows it
  to administrators); `INSERT`, `UPDATE` and `DELETE` are granted to nobody.
- All four functions are `SECURITY DEFINER` with `search_path` pinned to `public`.
  `EXECUTE` is revoked from `PUBLIC` and `anon`, and granted to `authenticated`.
  `fetch_pending_approvals`, `fetch_audit_logs` and `backup_school_data` each check
  `is_admin()` and return `{"error":"not_admin"}` rather than raising, so the caller shows
  a plain message instead of a broken screen.

## Notes

1. Nothing existing is altered: no column is dropped, no type changed, no policy on an
   existing table is touched. This migration only adds.
2. `log_audit_event` is safe for any signed-in role. The actor is taken from the session,
   so a family account logging a voucher print is recorded as that family, not as staff.
3. `backup_school_data` deliberately does **not** read `auth.users`. Passwords and sign-in
   internals are not part of a school data backup and are not exposed to the browser.
4. Every statement is idempotent and safe to re-run.
*/

CREATE TABLE IF NOT EXISTS public.school_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid,
  actor_name text NOT NULL DEFAULT 'Unknown user',
  actor_role text NOT NULL DEFAULT 'unknown',
  action text NOT NULL,
  category text NOT NULL DEFAULT 'system',
  entity_type text,
  entity_id uuid,
  entity_label text,
  student_id uuid,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS school_audit_logs_created_at_idx ON public.school_audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS school_audit_logs_actor_idx ON public.school_audit_logs (actor_id);
CREATE INDEX IF NOT EXISTS school_audit_logs_category_idx ON public.school_audit_logs (category);
CREATE INDEX IF NOT EXISTS school_audit_logs_action_idx ON public.school_audit_logs (action);
CREATE INDEX IF NOT EXISTS school_audit_logs_student_idx ON public.school_audit_logs (student_id);

ALTER TABLE public.school_audit_logs ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.school_audit_logs TO authenticated;

DROP POLICY IF EXISTS "audit_logs_select_admin" ON public.school_audit_logs;
CREATE POLICY "audit_logs_select_admin"
ON public.school_audit_logs FOR SELECT
TO authenticated
USING (is_admin());

-- No INSERT / UPDATE / DELETE policy exists on purpose. The log is append-only and is
-- written only by log_audit_event(), so no account can rewrite its own history.

CREATE OR REPLACE FUNCTION public.log_audit_event(
  p_action text,
  p_category text,
  p_entity_type text DEFAULT NULL,
  p_entity_id uuid DEFAULT NULL,
  p_entity_label text DEFAULT NULL,
  p_details jsonb DEFAULT '{}'::jsonb,
  p_student_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_id uuid := auth.uid();
  v_name text;
  v_role text;
BEGIN
  IF p_action IS NULL OR btrim(p_action) = '' THEN
    RETURN;
  END IF;

  -- The actor is read from the session, never from the caller, so an entry cannot be
  -- made to look like another person's work.
  IF v_id IS NOT NULL THEN
    SELECT up.full_name, up.role INTO v_name, v_role
    FROM user_profiles up
    WHERE up.id = v_id;
  END IF;

  INSERT INTO school_audit_logs (
    actor_id, actor_name, actor_role, action, category,
    entity_type, entity_id, entity_label, student_id, details
  ) VALUES (
    v_id,
    COALESCE(NULLIF(btrim(COALESCE(v_name, '')), ''), 'Unknown user'),
    COALESCE(v_role, 'unknown'),
    left(btrim(p_action), 160),
    left(COALESCE(NULLIF(btrim(p_category), ''), 'system'), 60),
    left(p_entity_type, 80),
    p_entity_id,
    left(p_entity_label, 240),
    p_student_id,
    COALESCE(p_details, '{}'::jsonb)
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.log_audit_event(text, text, text, uuid, text, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_audit_event(text, text, text, uuid, text, jsonb, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.fetch_pending_approvals()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_concessions jsonb;
  v_gate_passes jsonb;
  v_live_classes jsonb;
  v_gallery jsonb;
  v_withdrawals jsonb;
  v_certificates jsonb;
  v_counts jsonb;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(c)::jsonb ORDER BY c.requested_at DESC), '[]'::jsonb)
  INTO v_concessions
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      s.fee_concession_category AS category,
      s.fee_concession_percentage,
      s.fee_concession_amount,
      s.fee_balance,
      s.concession_approved_at AS requested_at
    FROM school_students s
    WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
      AND COALESCE(btrim(s.fee_concession_category), '') <> ''
    ORDER BY s.full_name
    LIMIT 200
  ) c;

  SELECT COALESCE(jsonb_agg(row_to_json(g)::jsonb ORDER BY g.requested_at DESC), '[]'::jsonb)
  INTO v_gate_passes
  FROM (
    SELECT
      l.id,
      l.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      l.gate_pass_id,
      l.leave_date,
      l.exit_time,
      l.reason,
      l.request_mode,
      l.created_at AS requested_at
    FROM school_half_day_leaves l
    LEFT JOIN school_students s ON s.id = l.student_id
    WHERE l.approval_status = 'pending'
    ORDER BY l.created_at DESC
    LIMIT 200
  ) g;

  SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.requested_at DESC), '[]'::jsonb)
  INTO v_live_classes
  FROM (
    SELECT
      lc.id,
      lc.class_name,
      lc.section_name,
      lc.subject_name,
      lc.lesson_topic,
      lc.teacher_name,
      lc.class_date,
      lc.start_time,
      lc.duration_minutes,
      lc.mode,
      COALESCE(lc.requested_at, lc.created_at) AS requested_at
    FROM school_live_classes lc
    WHERE lc.status = 'pending'
    ORDER BY lc.created_at DESC
    LIMIT 200
  ) v;

  SELECT COALESCE(jsonb_agg(row_to_json(m)::jsonb ORDER BY m.requested_at DESC), '[]'::jsonb)
  INTO v_gallery
  FROM (
    SELECT
      gm.id,
      gm.target_type,
      gm.student_id,
      gm.student_name,
      gm.class_name,
      gm.section_name,
      gm.title,
      gm.media_type,
      gm.media_url,
      gm.uploader_name,
      gm.uploader_role,
      gm.created_at AS requested_at
    FROM school_gallery_media gm
    WHERE gm.status = 'pending'
    ORDER BY gm.created_at DESC
    LIMIT 200
  ) m;

  SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY w.requested_at DESC), '[]'::jsonb)
  INTO v_withdrawals
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      COALESCE(s.leaving_status, 'Inactive') AS leaving_status,
      s.leaving_date,
      s.leaving_reason,
      s.leaving_certificate_number,
      s.slc_serial_number,
      s.fee_balance,
      s.leaving_date::timestamptz AS requested_at
    FROM school_students s
    WHERE s.status IN ('withdrawn', 'promoted')
    ORDER BY s.leaving_date DESC NULLS LAST
    LIMIT 200
  ) w;

  SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.requested_at DESC), '[]'::jsonb)
  INTO v_certificates
  FROM (
    SELECT
      c.id,
      c.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      c.certificate_type,
      c.certificate_number,
      c.title,
      c.issued_on,
      c.issued_by,
      COALESCE(c.created_at, c.issued_on::timestamptz) AS requested_at
    FROM school_student_certificates c
    LEFT JOIN school_students s ON s.id = c.student_id
    WHERE c.approval_status = 'pending'
    ORDER BY c.created_at DESC
    LIMIT 200
  ) t;

  v_counts := jsonb_build_object(
    'concessions', jsonb_array_length(v_concessions),
    'gate_passes', jsonb_array_length(v_gate_passes),
    'live_classes', jsonb_array_length(v_live_classes),
    'gallery', jsonb_array_length(v_gallery),
    'withdrawals', jsonb_array_length(v_withdrawals),
    'certificates', jsonb_array_length(v_certificates)
  );

  RETURN jsonb_build_object(
    'counts', v_counts,
    'total',
      jsonb_array_length(v_concessions) + jsonb_array_length(v_gate_passes)
      + jsonb_array_length(v_live_classes) + jsonb_array_length(v_gallery)
      + jsonb_array_length(v_withdrawals) + jsonb_array_length(v_certificates),
    'concessions', v_concessions,
    'gate_passes', v_gate_passes,
    'live_classes', v_live_classes,
    'gallery', v_gallery,
    'withdrawals', v_withdrawals,
    'certificates', v_certificates
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.fetch_pending_approvals() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_pending_approvals() TO authenticated;

CREATE OR REPLACE FUNCTION public.fetch_audit_logs(
  p_actor_id uuid DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_category text DEFAULT NULL,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_limit integer DEFAULT 300
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_entries jsonb;
  v_people jsonb;
  v_roles jsonb;
  v_categories jsonb;
  v_total integer;
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 300), 1), 2000);
  v_search text := NULLIF(btrim(COALESCE(p_search, '')), '');
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(l)::jsonb ORDER BY l.created_at DESC), '[]'::jsonb)
  INTO v_entries
  FROM (
    SELECT
      a.id,
      a.actor_id,
      a.actor_name,
      a.actor_role,
      a.action,
      a.category,
      a.entity_type,
      a.entity_id,
      a.entity_label,
      a.student_id,
      a.details,
      a.created_at
    FROM school_audit_logs a
    WHERE (p_actor_id IS NULL OR a.actor_id = p_actor_id)
      AND (p_role IS NULL OR p_role = '' OR a.actor_role = p_role)
      AND (p_category IS NULL OR p_category = '' OR a.category = p_category)
      AND (p_from IS NULL OR a.created_at >= p_from::timestamptz)
      AND (p_to IS NULL OR a.created_at < (p_to + 1)::timestamptz)
      AND (
        v_search IS NULL
        OR a.action ILIKE '%' || v_search || '%'
        OR a.actor_name ILIKE '%' || v_search || '%'
        OR COALESCE(a.entity_label, '') ILIKE '%' || v_search || '%'
        OR COALESCE(a.details::text, '') ILIKE '%' || v_search || '%'
      )
    ORDER BY a.created_at DESC
    LIMIT v_limit
  ) l;

  SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('id', a.actor_id, 'name', a.actor_name)), '[]'::jsonb)
  INTO v_people
  FROM school_audit_logs a
  WHERE a.actor_id IS NOT NULL;

  SELECT COALESCE(jsonb_agg(DISTINCT a.actor_role), '[]'::jsonb) INTO v_roles FROM school_audit_logs a;
  SELECT COALESCE(jsonb_agg(DISTINCT a.category), '[]'::jsonb) INTO v_categories FROM school_audit_logs a;

  SELECT count(*)::integer INTO v_total FROM school_audit_logs;

  RETURN jsonb_build_object(
    'entries', v_entries,
    'people', v_people,
    'roles', v_roles,
    'categories', v_categories,
    'total', v_total
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.fetch_audit_logs(uuid, text, text, date, date, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_audit_logs(uuid, text, text, date, date, text, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.backup_school_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_table text;
  v_tables text[];
  v_result jsonb := '{}'::jsonb;
  v_rows jsonb;
  v_actor text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  -- Every table in the schema is read from the catalogue, so a table added later is
  -- picked up without changing this function.
  SELECT array_agg(t.table_name ORDER BY t.table_name) INTO v_tables
  FROM information_schema.tables t
  WHERE t.table_schema = 'public' AND t.table_type = 'BASE TABLE';

  IF v_tables IS NULL THEN
    RETURN jsonb_build_object('error', 'no_tables');
  END IF;

  FOREACH v_table IN ARRAY v_tables LOOP
    EXECUTE format('SELECT COALESCE(jsonb_agg(to_jsonb(row_data)), ''[]''::jsonb) FROM public.%I row_data', v_table)
      INTO v_rows;
    v_result := v_result || jsonb_build_object(v_table, COALESCE(v_rows, '[]'::jsonb));
  END LOOP;

  SELECT up.full_name INTO v_actor FROM user_profiles up WHERE up.id = auth.uid();

  RETURN jsonb_build_object(
    'generated_at', now(),
    'generated_by', COALESCE(v_actor, 'Administrator'),
    'table_count', array_length(v_tables, 1),
    'tables', v_result
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.backup_school_data() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.backup_school_data() TO authenticated;
