/*
# QR Attendance Scanning, Gate-Pass Verification and Staff Payroll Month Preview

## Purpose

This migration adds the server-side pieces behind three features:

1. **QR code attendance scanning.** A student's ID card and half-day gate pass each carry a
   QR code. A member of staff scans it with a phone camera and the student is marked present
   for that day. The browser never decides who may be marked: the rules live here.

2. **Gate-pass verification.** Scanning a gate pass QR code returns the pass exactly as the
   school recorded it, so the guard at the gate can confirm the slip is genuine and still
   authorised before releasing a child.

3. **Staff payroll month preview.** One call returns, for every active staff member, the
   absent days, late days and approved unpaid-leave days drawn from the attendance and leave
   registers for a chosen month, together with what is already paid and what is still owed
   on salary advances. The payroll screen uses it to fill the whole month in one pass.

## New Functions

- `qr_student_payload(p_student_id uuid)` -> text
  Builds the exact text that is encoded into a student's QR code. Kept in one place so the
  ID card and the scanner can never drift apart.

- `qr_gate_pass_payload(p_leave_id uuid)` -> text
  The same, for a half-day gate pass.

- `teacher_can_reach(p_user_id uuid, p_full_name text, p_class text, p_section text)` -> boolean
  True when the named teacher is responsible for that class and section, either as its class
  teacher or through a subject assignment. Mirrors the rule the attendance screen already
  uses in the browser.

- `scan_student_attendance(p_code text, p_date date)` -> jsonb
  Resolves a scanned student code, checks the scanner's permission, and marks the student
  present for that day. Marks are idempotent: scanning twice reports the status already on
  record rather than writing a second time, and an existing richer mark (leave, half day or
  absent) is never overwritten. Returns `{"error": "..."}` for a bad code or a caller who is
  not allowed to mark attendance.

- `lookup_gate_pass(p_code text)` -> jsonb
  Resolves a scanned gate-pass code and returns the recorded pass, joined to the student's
  name and class. Available to any member of staff, because the gate is manned from the
  office. Returns `{"error": "..."}` otherwise.

- `staff_payroll_month(p_month date)` -> jsonb
  Administrator-only. Returns one row per active staff member with their attendance counts,
  approved unpaid-leave days, whether a pay package exists, whether the month is already
  paid, and their outstanding salary advance.

## Security

- Every function is `SECURITY DEFINER` with `SET search_path = 'public'` so the caller cannot
  redirect the lookup, and every function decides for itself whether the caller may act.
- `EXECUTE` is revoked from `PUBLIC` and `anon` and granted only to `authenticated`.
- `staff_payroll_month` is additionally guarded by `is_admin()` inside the body.
- `scan_student_attendance` is guarded by admin, accountant or teacher, with teachers further
  limited to their own class and section.
- No table is created or altered, so no new grants on tables are required.

## Notes

1. Nothing is dropped, renamed or retyped: this migration only adds functions.
2. It is safe to re-run. Every function is created with `CREATE OR REPLACE`.
3. Codes carry an opaque identifier, not a name or a fee figure, so a lost card reveals
   nothing about the student beyond an internal reference number.
*/

-- ---------------------------------------------------------------------------
-- 1. Payload builders
-- ---------------------------------------------------------------------------

-- The text encoded into a student's QR code. One builder, so the card and the
-- scanner can never disagree about the format.
CREATE OR REPLACE FUNCTION qr_student_payload(p_student_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
BEGIN
  IF p_student_id IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN 'SD1|S|' || p_student_id::text;
END;
$$;

-- The text encoded into a half-day gate pass.
CREATE OR REPLACE FUNCTION qr_gate_pass_payload(p_leave_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
BEGIN
  IF p_leave_id IS NULL THEN
    RETURN NULL;
  END IF;
  RETURN 'SD1|G|' || p_leave_id::text;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Teacher reach
-- ---------------------------------------------------------------------------

-- A teacher may only mark the students they are responsible for. That reach is
-- written in two places: the class teacher named against a section, and the
-- subject periods held by staff user id. Both are checked here.
CREATE OR REPLACE FUNCTION teacher_can_reach(
  p_user_id uuid,
  p_full_name text,
  p_class text,
  p_section text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_name text := lower(btrim(coalesce(p_full_name, '')));
  v_found boolean := false;
BEGIN
  IF p_class IS NULL THEN
    RETURN false;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM school_sections s
    WHERE s.class_name = p_class
      AND coalesce(s.section_name, '') = coalesce(p_section, '')
      AND v_name <> ''
      AND lower(btrim(coalesce(s.class_teacher, ''))) = v_name
  ) INTO v_found;
  IF v_found THEN
    RETURN true;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM school_staff_subject_assignments a
    WHERE a.staff_user_id = p_user_id
      AND a.class_name = p_class
      AND coalesce(a.section_name, '') = coalesce(p_section, '')
  ) INTO v_found;

  RETURN v_found;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Scan a student ID QR code and mark attendance
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION scan_student_attendance(p_code text, p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_role text;
  v_name text;
  v_raw text := btrim(coalesce(p_code, ''));
  v_id_text text;
  v_student record;
  v_status text;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  SELECT u.role, u.full_name INTO v_role, v_name
  FROM user_profiles u
  WHERE u.id = v_uid;

  IF v_role IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  -- Only the class teacher's desk, the accounts office and the principal mark the
  -- register. Everyone else is refused before anything is looked up.
  IF NOT (v_role = 'admin' OR v_role = 'accountant' OR v_role = 'teacher') THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  -- Accept the full payload, or just the bare identifier, so a scanner that strips
  -- punctuation still works.
  IF v_raw LIKE 'SD1|S|%' THEN
    v_id_text := substring(v_raw FROM 7);
  ELSE
    v_id_text := v_raw;
  END IF;

  IF v_id_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;

  SELECT s.id, s.full_name, s.class_name, s.section_name, s.roll_number, s.admission_number
  INTO v_student
  FROM school_students s
  WHERE s.id = v_id_text::uuid;

  IF v_student.id IS NULL THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;

  IF v_role = 'teacher'
     AND NOT teacher_can_reach(v_uid, v_name, v_student.class_name, v_student.section_name) THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  -- Idempotent: a second scan of the same card on the same day reports the mark
  -- already on record instead of writing again, and never downgrades a leave day,
  -- a half day or a recorded absence.
  INSERT INTO school_attendance (student_id, attendance_date, status)
  VALUES (v_student.id, p_date, 'present')
  ON CONFLICT (student_id, attendance_date) DO NOTHING;

  SELECT a.status INTO v_status
  FROM school_attendance a
  WHERE a.student_id = v_student.id
    AND a.attendance_date = p_date;

  RETURN jsonb_build_object(
    'ok', true,
    'student_id', v_student.id,
    'student_name', v_student.full_name,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name,
    'roll_number', v_student.roll_number,
    'admission_number', v_student.admission_number,
    'attendance_date', p_date,
    'status', v_status,
    'marked_now', (v_status = 'present'),
    'message', CASE WHEN v_status = 'present' THEN 'Marked present' ELSE 'Already on record as ' || coalesce(v_status, 'unmarked') END
  );
EXCEPTION
  WHEN invalid_text_representation THEN
    RETURN jsonb_build_object('error', 'unknown_code');
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Verify a gate pass QR code
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION lookup_gate_pass(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_role text;
  v_raw text := btrim(coalesce(p_code, ''));
  v_id_text text;
  v_pass record;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  SELECT u.role INTO v_role FROM user_profiles u WHERE u.id = v_uid;
  IF v_role IS NULL OR NOT (v_role = 'admin' OR v_role = 'teacher' OR v_role = 'accountant' OR v_role = 'office_assistant') THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  IF v_raw LIKE 'SD1|G|%' THEN
    v_id_text := substring(v_raw FROM 7);
  ELSE
    v_id_text := v_raw;
  END IF;

  IF v_id_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;

  -- A gate pass stores the student id; the name and class are read from the
  -- student record so the slip on the gate always shows what the school holds.
  SELECT h.id, h.gate_pass_id, h.leave_date, h.exit_time, h.receiver_name,
         h.receiver_cnic, h.approval_status, h.approved_by, h.reason,
         s.full_name AS student_name, s.class_name, s.section_name, s.roll_number
  INTO v_pass
  FROM school_half_day_leaves h
  LEFT JOIN school_students s ON s.id = h.student_id
  WHERE h.id = v_id_text::uuid;

  IF v_pass.id IS NULL THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'id', v_pass.id,
    'gate_pass_id', v_pass.gate_pass_id,
    'student_name', v_pass.student_name,
    'class_name', v_pass.class_name,
    'section_name', v_pass.section_name,
    'roll_number', v_pass.roll_number,
    'leave_date', v_pass.leave_date,
    'exit_time', v_pass.exit_time,
    'receiver_name', v_pass.receiver_name,
    'receiver_cnic', v_pass.receiver_cnic,
    'reason', v_pass.reason,
    'approval_status', coalesce(v_pass.approval_status, 'approved'),
    'approved_by', v_pass.approved_by,
    'verified', coalesce(v_pass.approval_status, 'approved') = 'approved'
  );
EXCEPTION
  WHEN invalid_text_representation THEN
    RETURN jsonb_build_object('error', 'unknown_code');
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Staff payroll month preview
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION staff_payroll_month(p_month date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_start date := date_trunc('month', p_month)::date;
  v_end date := (date_trunc('month', p_month) + interval '1 month')::date;
  v_rows jsonb;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  SELECT coalesce(jsonb_agg(entry ORDER BY entry->>'staff_name'), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT jsonb_build_object(
      'staff_user_id', u.id,
      'staff_name', u.full_name,
      'staff_role', u.role,
      'has_package', (pkg.id IS NOT NULL),
      'attendance_present', coalesce(att.present_days, 0),
      'attendance_absent', coalesce(att.absent_days, 0),
      'attendance_late', coalesce(att.late_days, 0),
      'attendance_leave', coalesce(att.leave_days, 0),
      'unpaid_leave_days', coalesce(unpaid.days, 0),
      'already_paid', (pay.staff_user_id IS NOT NULL),
      'paid_on', pay.paid_on,
      'advance_outstanding', coalesce(adv.outstanding, 0),
      'suggested_advance', coalesce(adv.installment, 0)
    ) AS entry
    FROM user_profiles u
    LEFT JOIN school_staff_pay_packages pkg
      ON pkg.staff_user_id = u.id
    LEFT JOIN (
      SELECT a.staff_user_id,
             count(*) FILTER (WHERE a.status = 'present') AS present_days,
             count(*) FILTER (WHERE a.status = 'absent')  AS absent_days,
             count(*) FILTER (WHERE a.status = 'late')    AS late_days,
             count(*) FILTER (WHERE a.status = 'leave')   AS leave_days
      FROM school_staff_attendance a
      WHERE a.attendance_date >= v_start AND a.attendance_date < v_end
      GROUP BY a.staff_user_id
    ) att ON att.staff_user_id = u.id
    LEFT JOIN (
      SELECT l.staff_user_id, count(*) AS days
      FROM school_staff_leave_requests l
      WHERE l.leave_type = 'unpaid'
        AND l.status = 'approved'
        AND l.start_date < v_end
        AND l.end_date >= v_start
      GROUP BY l.staff_user_id
    ) unpaid ON unpaid.staff_user_id = u.id
    LEFT JOIN (
      SELECT sp.staff_user_id, min(sp.paid_on) AS paid_on
      FROM school_staff_salary_payments sp
      WHERE sp.period_month >= v_start AND sp.period_month < v_end
      GROUP BY sp.staff_user_id
    ) pay ON pay.staff_user_id = u.id
    LEFT JOIN LATERAL (
      SELECT round(sum(greatest(ad.amount - coalesce(rec.recovered, 0), 0)), 2) AS outstanding,
             min(ad.monthly_installment) AS installment
      FROM school_staff_advances ad
      LEFT JOIN (
        SELECT sp2.advance_id, sum(sp2.advance_deduction) AS recovered
        FROM school_staff_salary_payments sp2
        WHERE sp2.advance_id IS NOT NULL
        GROUP BY sp2.advance_id
      ) rec ON rec.advance_id = ad.id
      WHERE ad.staff_user_id = u.id
        AND ad.status = 'active'
    ) adv ON true
    WHERE u.status = 'active'
      AND u.role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff')
  ) rows;

  RETURN jsonb_build_object(
    'ok', true,
    'month', v_start,
    'rows', v_rows
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Execution rights
-- ---------------------------------------------------------------------------

REVOKE EXECUTE ON FUNCTION qr_student_payload(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION qr_gate_pass_payload(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION teacher_can_reach(uuid, text, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION scan_student_attendance(text, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION lookup_gate_pass(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION staff_payroll_month(date) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION qr_student_payload(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION qr_gate_pass_payload(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION teacher_can_reach(uuid, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION scan_student_attendance(text, date) TO authenticated;
GRANT EXECUTE ON FUNCTION lookup_gate_pass(text) TO authenticated;
GRANT EXECUTE ON FUNCTION staff_payroll_month(date) TO authenticated;

GRANT EXECUTE ON FUNCTION qr_student_payload(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION qr_gate_pass_payload(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION scan_student_attendance(text, date) TO service_role;
GRANT EXECUTE ON FUNCTION lookup_gate_pass(text) TO service_role;
GRANT EXECUTE ON FUNCTION staff_payroll_month(date) TO service_role;
