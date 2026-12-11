/*
# Admin Approval Centre — decision functions

1. Purpose
The unified Pending Approvals screen lets an administrator approve or decline every
item that is waiting for a decision, from one place. Four of those queues already had
a database function behind them (fee concessions, gate passes, live classes, media,
certificates). Three decisions were missing and are added here:

- Declining a half-day gate pass request.
- Declining a certificate that was issued but not yet released.
- Confirming a withdrawal / leaving record (and its already-issued SLC) as reviewed.

2. Why these are written as functions rather than left to the screen
The gate pass table and the certificate table both carry a database rule that the
status may only ever be "pending" or "approved". A declined request therefore cannot
be stored as a "rejected" row — it must be withdrawn. These functions do that
withdrawal inside the database, so the rule stays intact and the screen never has to
write a forbidden value. Each one refuses to touch anything that is not still pending,
so an already-released pass or certificate can never be destroyed by a late click.

3. New Functions
- `admin_reject_gate_pass(p_leave_id uuid)` — administrator only. Removes a gate pass
  request that is still waiting for release. Refuses if the pass has already been
  approved. Returns `{"ok":true}` or `{"error":"..."}`.
- `admin_reject_certificate(p_id uuid)` — administrator only. Removes a certificate
  that was issued but never released to the family. Refuses if it has already been
  approved. Returns `{"ok":true}` or `{"error":"..."}`.
- `admin_confirm_withdrawal(p_student_id uuid, p_note text)` — administrator only.
  Records that an administrator has reviewed a leaving record and the SLC serial
  number already issued with it. Writes an entry to the activity log and returns
  `{"ok":true, "student_name":..., "slc_serial_number":...}`. It does not change the
  student's status: the student remains Inactive or Pass Out exactly as recorded.

4. Activity log
All three write an entry to `public.school_audit_logs` through the existing
`log_audit_event` function, so an approval or a decline made from the new screen is
recorded against the signed-in administrator just like every other action.

5. Security
- Every function is `SECURITY DEFINER` with a pinned `search_path`.
- Every function checks `is_admin()` first and returns `{"error":"not_admin"}` rather
  than raising, so the screen can show a plain message.
- EXECUTE is revoked from PUBLIC and anon and granted to authenticated only; the
  `is_admin()` check inside is what actually restricts them to administrators.

6. Notes
- Nothing is dropped, renamed or retyped. No existing data is modified by applying
  this migration; the functions only run when an administrator presses a button.
- Safe to re-run: every function is created or replaced.
*/

CREATE OR REPLACE FUNCTION public.admin_reject_gate_pass(p_leave_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_student_id uuid;
  v_student_name text;
  v_gate_pass_id text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  IF p_leave_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That gate pass request could not be found.');
  END IF;

  SELECT l.approval_status, l.student_id, l.gate_pass_id, s.full_name
    INTO v_status, v_student_id, v_gate_pass_id, v_student_name
  FROM school_half_day_leaves l
  LEFT JOIN school_students s ON s.id = l.student_id
  WHERE l.id = p_leave_id;

  IF v_status IS NULL THEN
    RETURN jsonb_build_object('error', 'That gate pass request no longer exists.');
  END IF;

  IF v_status <> 'pending' THEN
    RETURN jsonb_build_object('error', 'That gate pass has already been released, so it cannot be declined.');
  END IF;

  DELETE FROM school_half_day_leaves WHERE id = p_leave_id;

  PERFORM log_audit_event(
    'gate_pass_rejected',
    'approvals',
    'half_day_leave',
    p_leave_id,
    COALESCE(v_student_name, 'Student') || ' — gate pass ' || COALESCE(v_gate_pass_id, ''),
    jsonb_build_object('gate_pass_id', v_gate_pass_id, 'decision', 'rejected'),
    v_student_id
  );

  RETURN jsonb_build_object('ok', true, 'student_name', COALESCE(v_student_name, ''));
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_reject_certificate(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_student_id uuid;
  v_student_name text;
  v_number text;
  v_title text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  IF p_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That certificate could not be found.');
  END IF;

  SELECT c.approval_status, c.student_id, c.certificate_number, c.title, s.full_name
    INTO v_status, v_student_id, v_number, v_title, v_student_name
  FROM school_student_certificates c
  LEFT JOIN school_students s ON s.id = c.student_id
  WHERE c.id = p_id;

  IF v_status IS NULL THEN
    RETURN jsonb_build_object('error', 'That certificate no longer exists.');
  END IF;

  IF v_status <> 'pending' THEN
    RETURN jsonb_build_object('error', 'That certificate has already been released to the family, so it cannot be declined.');
  END IF;

  DELETE FROM school_student_certificates WHERE id = p_id;

  PERFORM log_audit_event(
    'certificate_rejected',
    'approvals',
    'student_certificate',
    p_id,
    COALESCE(v_student_name, 'Student') || ' — ' || COALESCE(NULLIF(v_title, ''), 'certificate'),
    jsonb_build_object('certificate_number', v_number, 'decision', 'rejected'),
    v_student_id
  );

  RETURN jsonb_build_object('ok', true, 'student_name', COALESCE(v_student_name, ''));
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_confirm_withdrawal(p_student_id uuid, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student_name text;
  v_status text;
  v_leaving_status text;
  v_slc text;
  v_certificate text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  IF p_student_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That leaving record could not be found.');
  END IF;

  SELECT s.full_name, s.status, s.leaving_status, s.slc_serial_number, s.leaving_certificate_number
    INTO v_student_name, v_status, v_leaving_status, v_slc, v_certificate
  FROM school_students s
  WHERE s.id = p_student_id;

  IF v_student_name IS NULL THEN
    RETURN jsonb_build_object('error', 'That student record no longer exists.');
  END IF;

  IF v_status NOT IN ('withdrawn', 'promoted') THEN
    RETURN jsonb_build_object('error', 'That student is on the active roll, so there is no leaving record to confirm.');
  END IF;

  PERFORM log_audit_event(
    'withdrawal_confirmed',
    'approvals',
    'student',
    p_student_id,
    v_student_name || ' — ' || COALESCE(v_leaving_status, 'leaving') || ' record reviewed',
    jsonb_build_object(
      'leaving_status', v_leaving_status,
      'slc_serial_number', v_slc,
      'leaving_certificate_number', v_certificate,
      'note', NULLIF(btrim(COALESCE(p_note, '')), ''),
      'decision', 'approved'
    ),
    p_student_id
  );

  RETURN jsonb_build_object('ok', true, 'student_name', v_student_name, 'slc_serial_number', v_slc);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.admin_reject_gate_pass(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_reject_certificate(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_confirm_withdrawal(uuid, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.admin_reject_gate_pass(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_reject_certificate(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_confirm_withdrawal(uuid, text) TO authenticated;
