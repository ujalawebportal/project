/*
# Half-day gate pass approval workflow

## 1. Purpose
The accounts office (Accountant role) may raise a half-day gate pass request, but the
pass itself may only be issued and printed once the principal (Administrator) or an
Office Assistant has approved it. Until then the request is held as "pending".

## 2. Table changes — `school_half_day_leaves`
- `approval_status` (text, NOT NULL, default 'approved') — 'pending' while a request is
  waiting for approval, 'approved' once it may be printed.
- `approved_by_user` (uuid) — the account that approved the pass.
- `approved_at` (timestamptz) — when the approval happened.
- A CHECK constraint limits `approval_status` to 'pending' or 'approved'.
Rows that already exist keep the default 'approved' because they were issued under the
previous flow, so no historical pass changes meaning.

## 3. Functions
### `create_half_day_leave(...)` (re-created, same signature)
- When the caller is an Accountant, the row is saved with `approval_status = 'pending'`.
  No attendance change and no parent portal notification are written — the student is
  not treated as released until somebody approves the request.
- Every other member of staff keeps the previous behaviour: the pass is approved
  immediately, attendance is set to Half-Day and the parent is notified.
- The role is read from `user_profiles` inside the function, so an Accountant cannot
  obtain an approved pass by calling the API directly.

### `approve_half_day_leave(p_leave_id uuid)` (new)
- Only an Administrator or an Office Assistant may call it (checked in the function).
- Marks the pass approved, records the approver's name and id, sets that day's
  attendance to Half-Day and writes the parent's portal notification.
- Returns the updated gate pass as JSON.

## 4. Security
- Both functions are SECURITY DEFINER with a fixed `search_path = public`.
- EXECUTE is revoked from PUBLIC and anon and granted to authenticated only.
- Row level security on `school_half_day_leaves` is unchanged; the new columns are
  written only through these functions.

## 5. Notes
- Idempotent: safe to run more than once, and safe on a brand new database.
- No existing column is dropped, renamed or retyped.
*/

ALTER TABLE public.school_half_day_leaves
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved';

ALTER TABLE public.school_half_day_leaves
  ADD COLUMN IF NOT EXISTS approved_by_user uuid;

ALTER TABLE public.school_half_day_leaves
  ADD COLUMN IF NOT EXISTS approved_at timestamptz;

ALTER TABLE public.school_half_day_leaves
  DROP CONSTRAINT IF EXISTS school_half_day_leaves_approval_status_check;

ALTER TABLE public.school_half_day_leaves
  ADD CONSTRAINT school_half_day_leaves_approval_status_check
  CHECK (approval_status IN ('pending', 'approved'));

CREATE OR REPLACE FUNCTION public.create_half_day_leave(
  p_student_id uuid,
  p_request_mode text,
  p_receiver_name text,
  p_receiver_cnic text,
  p_reason text,
  p_approved_by text,
  p_receiver_photo_url text DEFAULT NULL::text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_gate_pass_id text;
  v_leave_id uuid;
  v_leave_record json;
  v_student_name text;
  v_class_name text;
  v_section_name text;
  v_day_name text;
  v_date_text text;
  v_time_text text;
  v_notification_body text;
  v_today date := CURRENT_DATE;
  v_needs_approval boolean;
  v_status text;
BEGIN
  IF p_request_mode NOT IN ('In-Person', 'Phone Call') THEN
    RAISE EXCEPTION 'Invalid request_mode: must be In-Person or Phone Call';
  END IF;

  IF NULLIF(TRIM(p_receiver_name), '') IS NULL
     OR NULLIF(TRIM(p_receiver_cnic), '') IS NULL
     OR NULLIF(TRIM(p_reason), '') IS NULL
     OR NULLIF(TRIM(p_approved_by), '') IS NULL THEN
    RAISE EXCEPTION 'All fields (receiver_name, receiver_cnic, reason, approved_by) are required';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role = 'accountant' AND status = 'active'
  ) INTO v_needs_approval;

  v_status := CASE WHEN v_needs_approval THEN 'pending' ELSE 'approved' END;

  v_gate_pass_id := 'GP-' || lpad(nextval('school_half_day_leaves_seq')::text, 4, '0');

  SELECT full_name, class_name, section_name
  INTO v_student_name, v_class_name, v_section_name
  FROM school_students
  WHERE id = p_student_id;

  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'Student not found';
  END IF;

  INSERT INTO school_half_day_leaves (
    student_id, leave_date, exit_time, request_mode, receiver_name, receiver_cnic,
    reason, approved_by, gate_pass_id, receiver_photo_url, approval_status,
    approved_by_user, approved_at
  )
  VALUES (
    p_student_id, v_today, now(), p_request_mode, p_receiver_name, p_receiver_cnic,
    p_reason, p_approved_by, v_gate_pass_id, p_receiver_photo_url, v_status,
    CASE WHEN v_needs_approval THEN NULL ELSE auth.uid() END,
    CASE WHEN v_needs_approval THEN NULL ELSE now() END
  )
  RETURNING id INTO v_leave_id;

  IF NOT v_needs_approval THEN
    INSERT INTO school_attendance (student_id, attendance_date, status, note)
    VALUES (p_student_id, v_today, 'half_day', 'Half-day gate pass issued')
    ON CONFLICT (student_id, attendance_date)
    DO UPDATE SET status = 'half_day', note = 'Half-day gate pass issued';

    v_day_name := btrim(to_char(v_today, 'Day'));
    v_date_text := to_char(v_today, 'DD Month YYYY');
    v_time_text := to_char(now(), 'HH12:MI AM');
    v_notification_body := 'Half-Day Alert: ' || v_student_name || ' (Class ' || COALESCE(NULLIF(TRIM(v_class_name), ''), '') ||
      ') has been released from school on ' || v_day_name || ', ' || v_date_text || ' at exactly ' || v_time_text ||
      '. Handed over to: ' || p_receiver_name || ' (CNIC: ' || p_receiver_cnic || ').';

    INSERT INTO school_portal_notifications (student_id, notification_type, title, body, attendance_date, created_by)
    VALUES (p_student_id, 'half_day_alert', 'Half-Day Gate Pass', v_notification_body, v_today, auth.uid())
    ON CONFLICT (student_id, notification_type, attendance_date)
    DO UPDATE SET title = 'Half-Day Gate Pass', body = v_notification_body;
  END IF;

  SELECT json_build_object(
    'id', h.id,
    'gate_pass_id', h.gate_pass_id,
    'student_id', h.student_id,
    'student_name', v_student_name,
    'class_name', v_class_name,
    'section_name', v_section_name,
    'leave_date', h.leave_date,
    'exit_time', h.exit_time,
    'request_mode', h.request_mode,
    'receiver_name', h.receiver_name,
    'receiver_cnic', h.receiver_cnic,
    'reason', h.reason,
    'approved_by', h.approved_by,
    'receiver_photo_url', h.receiver_photo_url,
    'approval_status', h.approval_status,
    'created_at', h.created_at
  )
  INTO v_leave_record
  FROM school_half_day_leaves h
  WHERE h.id = v_leave_id;

  RETURN v_leave_record;
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_half_day_leave(p_leave_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_leave record;
  v_approver text;
  v_student_name text;
  v_class_name text;
  v_day_name text;
  v_date_text text;
  v_time_text text;
  v_notification_body text;
  v_allowed boolean;
BEGIN
  SELECT (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.user_profiles
      WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
    )
  ) INTO v_allowed;

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Only an administrator or an office assistant can approve a gate pass';
  END IF;

  SELECT * INTO v_leave FROM public.school_half_day_leaves WHERE id = p_leave_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Gate pass not found';
  END IF;

  SELECT full_name INTO v_approver FROM public.user_profiles WHERE id = auth.uid();
  v_approver := COALESCE(NULLIF(TRIM(v_approver), ''), 'Office');

  UPDATE public.school_half_day_leaves
  SET approval_status = 'approved',
      approved_by = v_approver,
      approved_by_user = auth.uid(),
      approved_at = now()
  WHERE id = p_leave_id;

  SELECT full_name, class_name INTO v_student_name, v_class_name
  FROM public.school_students WHERE id = v_leave.student_id;

  INSERT INTO school_attendance (student_id, attendance_date, status, note)
  VALUES (v_leave.student_id, v_leave.leave_date, 'half_day', 'Half-day gate pass issued')
  ON CONFLICT (student_id, attendance_date)
  DO UPDATE SET status = 'half_day', note = 'Half-day gate pass issued';

  v_day_name := btrim(to_char(v_leave.leave_date, 'Day'));
  v_date_text := to_char(v_leave.leave_date, 'DD Month YYYY');
  v_time_text := to_char(v_leave.exit_time, 'HH12:MI AM');
  v_notification_body := 'Half-Day Alert: ' || COALESCE(v_student_name, 'The student') || ' (Class ' || COALESCE(NULLIF(TRIM(v_class_name), ''), '') ||
    ') has been released from school on ' || v_day_name || ', ' || v_date_text || ' at exactly ' || v_time_text ||
    '. Handed over to: ' || v_leave.receiver_name || ' (CNIC: ' || v_leave.receiver_cnic || ').';

  INSERT INTO school_portal_notifications (student_id, notification_type, title, body, attendance_date, created_by)
  VALUES (v_leave.student_id, 'half_day_alert', 'Half-Day Gate Pass', v_notification_body, v_leave.leave_date, auth.uid())
  ON CONFLICT (student_id, notification_type, attendance_date)
  DO UPDATE SET title = 'Half-Day Gate Pass', body = v_notification_body;

  SELECT json_build_object(
    'id', h.id,
    'gate_pass_id', h.gate_pass_id,
    'student_id', h.student_id,
    'student_name', v_student_name,
    'class_name', v_class_name,
    'section_name', v_class_name,
    'leave_date', h.leave_date,
    'exit_time', h.exit_time,
    'request_mode', h.request_mode,
    'receiver_name', h.receiver_name,
    'receiver_cnic', h.receiver_cnic,
    'reason', h.reason,
    'approved_by', h.approved_by,
    'receiver_photo_url', h.receiver_photo_url,
    'approval_status', h.approval_status,
    'created_at', h.created_at
  )
  INTO v_leave
  FROM public.school_half_day_leaves h
  WHERE h.id = p_leave_id;

  RETURN v_leave;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.create_half_day_leave(uuid, text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_half_day_leave(uuid, text, text, text, text, text, text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.approve_half_day_leave(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_half_day_leave(uuid) TO authenticated;
