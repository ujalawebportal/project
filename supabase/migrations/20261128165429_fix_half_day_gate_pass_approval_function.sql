/*
# Fix the half-day gate pass approval function

## 1. Purpose
Two defects in `approve_half_day_leave` are corrected:
- The returned gate pass reported the class name in the `section_name` field.
- The JSON result was written into the row variable. It now uses its own variable.

## 2. Changes
- `approve_half_day_leave(p_leave_id uuid)` re-created with the corrections above.
- No table, column or policy is touched. Signature and permissions are unchanged.

## 3. Notes
- Idempotent and safe on an empty database.
*/

CREATE OR REPLACE FUNCTION public.approve_half_day_leave(p_leave_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_leave record;
  v_result json;
  v_approver text;
  v_student_name text;
  v_class_name text;
  v_section_name text;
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

  SELECT full_name, class_name, section_name
  INTO v_student_name, v_class_name, v_section_name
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
  INTO v_result
  FROM public.school_half_day_leaves h
  WHERE h.id = p_leave_id;

  RETURN v_result;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.approve_half_day_leave(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_half_day_leave(uuid) TO authenticated;
