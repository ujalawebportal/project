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


CREATE OR REPLACE FUNCTION public.qr_staff_payload(p_user_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
  SELECT 'SD1|ST|' || p_user_id::text;
$$;
CREATE OR REPLACE FUNCTION public.scan_staff_check_in(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_profile record;
  v_staff record;
  v_code text := trim(p_code);
  v_staff_id uuid;
  v_parts text[];
  v_existing record;
  v_opening_time text;
  v_is_late boolean;
  v_now timestamptz := now();
  v_status text;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  SELECT role, full_name INTO v_profile
  FROM public.user_profiles
  WHERE id = v_uid;
  IF v_profile IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  IF v_profile.role NOT IN ('admin', 'accountant', 'teacher') THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  -- Parse the code: accept 'SD1|ST|<uuid>' or a bare uuid.
  v_parts := string_to_array(v_code, '|');
  IF array_length(v_parts, 1) = 3 AND v_parts[1] = 'SD1' AND v_parts[2] = 'ST' THEN
    v_staff_id := v_parts[3]::uuid;
  ELSIF v_code ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_staff_id := v_code::uuid;
  ELSE
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;
  -- Look up the staff member.
  SELECT id, full_name, role INTO v_staff
  FROM public.user_profiles
  WHERE id = v_staff_id
    AND role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff');
  IF v_staff IS NULL THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;
  -- Read the school opening time (default 08:00).
  SELECT value INTO v_opening_time
  FROM public.school_system_settings
  WHERE id = 'school_opening_time';
  IF v_opening_time IS NULL THEN
    v_opening_time := '08:00';
  END IF;
  v_is_late := (v_now::time)::text > v_opening_time;
  -- Check for an existing row today.
  SELECT staff_user_id, status, check_in_at, check_out_at INTO v_existing
  FROM public.school_staff_attendance
  WHERE staff_user_id = v_staff_id
    AND attendance_date = (v_now AT TIME ZONE 'Asia/Karachi')::date
  LIMIT 1;
  IF v_existing IS NULL THEN
    -- First scan of the day: check-in.
    v_status := CASE WHEN v_is_late THEN 'late' ELSE 'present' END;
    INSERT INTO public.school_staff_attendance
      (staff_user_id, attendance_date, status, check_in_at, marked_by, updated_at)
    VALUES
      (v_staff_id, (v_now AT TIME ZONE 'Asia/Karachi')::date, v_status, v_now, v_uid, v_now)
    ON CONFLICT (staff_user_id, attendance_date) DO NOTHING;
    RETURN jsonb_build_object(
      'ok', true,
      'action', 'check_in',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_status,
      'check_in_at', to_char(v_now, 'HH24:MI'),
      'check_out_at', null,
      'message', v_staff.full_name || ' checked in at ' || to_char(v_now, 'HH24:MI') ||
        CASE WHEN v_is_late THEN ' (late — after ' || v_opening_time || ')' ELSE '' END
    );
  ELSIF v_existing.check_in_at IS NOT NULL AND v_existing.check_out_at IS NULL THEN
    -- Second scan: check-out.
    UPDATE public.school_staff_attendance
    SET check_out_at = v_now, updated_at = v_now
    WHERE staff_user_id = v_staff_id
      AND attendance_date = (v_now AT TIME ZONE 'Asia/Karachi')::date;
    RETURN jsonb_build_object(
      'ok', true,
      'action', 'check_out',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_existing.status,
      'check_in_at', to_char(v_existing.check_in_at, 'HH24:MI'),
      'check_out_at', to_char(v_now, 'HH24:MI'),
      'message', v_staff.full_name || ' checked out at ' || to_char(v_now, 'HH24:MI')
    );
  ELSE
    -- Already checked in and out.
    RETURN jsonb_build_object(
      'ok', false,
      'action', 'already_done',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_existing.status,
      'check_in_at', to_char(v_existing.check_in_at, 'HH24:MI'),
      'check_out_at', to_char(v_existing.check_out_at, 'HH24:MI'),
      'message', v_staff.full_name || ' has already checked in and out today.'
    );
  END IF;
EXCEPTION
  WHEN invalid_text_representation THEN
    RETURN jsonb_build_object('error', 'unknown_code');
END;
$$;
REVOKE EXECUTE ON FUNCTION public.qr_staff_payload(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.qr_staff_payload(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qr_staff_payload(uuid) TO service_role;
REVOKE EXECUTE ON FUNCTION public.scan_staff_check_in(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO service_role;


CREATE OR REPLACE FUNCTION public.scan_staff_check_in(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_profile record;
  v_staff record;
  v_code text := trim(p_code);
  v_staff_id uuid;
  v_parts text[];
  v_existing record;
  v_opening_time text;
  v_is_late boolean;
  v_now timestamptz := now();
  v_status text;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  SELECT role, full_name INTO v_profile
  FROM public.user_profiles
  WHERE id = v_uid;
  IF v_profile IS NULL THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  IF v_profile.role NOT IN ('admin', 'accountant', 'office_assistant') THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  -- Parse the code: accept 'SD1|ST|<uuid>' or a bare uuid.
  v_parts := string_to_array(v_code, '|');
  IF array_length(v_parts, 1) = 3 AND v_parts[1] = 'SD1' AND v_parts[2] = 'ST' THEN
    v_staff_id := v_parts[3]::uuid;
  ELSIF v_code ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_staff_id := v_code::uuid;
  ELSE
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;
  -- Look up the staff member.
  SELECT id, full_name, role INTO v_staff
  FROM public.user_profiles
  WHERE id = v_staff_id
    AND role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff');
  IF v_staff IS NULL THEN
    RETURN jsonb_build_object('error', 'unknown_code');
  END IF;
  -- Read the school opening time (default 08:00).
  SELECT value INTO v_opening_time
  FROM public.school_system_settings
  WHERE id = 'school_opening_time';
  IF v_opening_time IS NULL THEN
    v_opening_time := '08:00';
  END IF;
  v_is_late := (v_now::time)::text > v_opening_time;
  -- Check for an existing row today.
  SELECT staff_user_id, status, check_in_at, check_out_at INTO v_existing
  FROM public.school_staff_attendance
  WHERE staff_user_id = v_staff_id
    AND attendance_date = (v_now AT TIME ZONE 'Asia/Karachi')::date
  LIMIT 1;
  IF v_existing IS NULL THEN
    -- First scan of the day: check-in.
    v_status := CASE WHEN v_is_late THEN 'late' ELSE 'present' END;
    INSERT INTO public.school_staff_attendance
      (staff_user_id, attendance_date, status, check_in_at, marked_by, updated_at)
    VALUES
      (v_staff_id, (v_now AT TIME ZONE 'Asia/Karachi')::date, v_status, v_now, v_uid, v_now)
    ON CONFLICT (staff_user_id, attendance_date) DO NOTHING;
    RETURN jsonb_build_object(
      'ok', true,
      'action', 'check_in',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_status,
      'check_in_at', to_char(v_now, 'HH24:MI'),
      'check_out_at', null,
      'message', v_staff.full_name || ' checked in at ' || to_char(v_now, 'HH24:MI') ||
        CASE WHEN v_is_late THEN ' (late — after ' || v_opening_time || ')' ELSE '' END
    );
  ELSIF v_existing.check_in_at IS NOT NULL AND v_existing.check_out_at IS NULL THEN
    -- Second scan: check-out.
    UPDATE public.school_staff_attendance
    SET check_out_at = v_now, updated_at = v_now
    WHERE staff_user_id = v_staff_id
      AND attendance_date = (v_now AT TIME ZONE 'Asia/Karachi')::date;
    RETURN jsonb_build_object(
      'ok', true,
      'action', 'check_out',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_existing.status,
      'check_in_at', to_char(v_existing.check_in_at, 'HH24:MI'),
      'check_out_at', to_char(v_now, 'HH24:MI'),
      'message', v_staff.full_name || ' checked out at ' || to_char(v_now, 'HH24:MI')
    );
  ELSE
    -- Already checked in and out.
    RETURN jsonb_build_object(
      'ok', false,
      'action', 'already_done',
      'staff_user_id', v_staff_id,
      'staff_name', v_staff.full_name,
      'staff_role', v_staff.role,
      'status', v_existing.status,
      'check_in_at', to_char(v_existing.check_in_at, 'HH24:MI'),
      'check_out_at', to_char(v_existing.check_out_at, 'HH24:MI'),
      'message', v_staff.full_name || ' has already checked in and out today.'
    );
  END IF;
EXCEPTION
  WHEN invalid_text_representation THEN
    RETURN jsonb_build_object('error', 'unknown_code');
END;
$$;
REVOKE EXECUTE ON FUNCTION public.scan_staff_check_in(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO service_role;


ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS force_password_change boolean NOT NULL DEFAULT false;
CREATE OR REPLACE FUNCTION public.admin_set_password(
  p_user_id uuid,
  p_password text,
  p_force_change boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  target_role text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can reset passwords';
  END IF;
  IF p_password IS NULL OR length(p_password) < 6 THEN
    RAISE EXCEPTION 'Password must be at least 6 characters';
  END IF;
  SELECT role INTO target_role FROM public.user_profiles WHERE id = p_user_id;
  IF target_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF target_role = 'admin' AND p_user_id <> auth.uid() THEN
    RAISE EXCEPTION 'An administrator password can only be changed by that administrator';
  END IF;
  UPDATE auth.users
  SET encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')),
      updated_at = now()
  WHERE id = p_user_id;
  UPDATE public.user_profiles
  SET force_password_change = p_force_change
  WHERE id = p_user_id;
END $function$;
CREATE OR REPLACE FUNCTION public.clear_force_password_change()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE public.user_profiles
  SET force_password_change = false
  WHERE id = auth.uid();
END $function$;
REVOKE EXECUTE ON FUNCTION public.clear_force_password_change() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clear_force_password_change() TO authenticated;


ALTER TABLE public.school_fee_challans
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_fee_payments
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_attendance
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_fee_structures
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
DO $$
DECLARE
  cur_session uuid;
BEGIN
  SELECT id INTO cur_session FROM public.school_academic_sessions WHERE is_current = true LIMIT 1;
  IF cur_session IS NOT NULL THEN
    UPDATE public.school_fee_challans SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_fee_payments SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_attendance SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_exam_marks SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_exam_subjects SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_fee_structures SET session_id = cur_session WHERE session_id IS NULL;
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS school_fee_challans_session_idx ON public.school_fee_challans(session_id);
CREATE INDEX IF NOT EXISTS school_fee_payments_session_idx ON public.school_fee_payments(session_id);
CREATE INDEX IF NOT EXISTS school_attendance_session_idx ON public.school_attendance(session_id);
CREATE INDEX IF NOT EXISTS school_exam_marks_session_idx ON public.school_exam_marks(session_id);
CREATE INDEX IF NOT EXISTS school_exam_subjects_session_idx ON public.school_exam_subjects(session_id);
CREATE INDEX IF NOT EXISTS school_fee_structures_session_idx ON public.school_fee_structures(session_id);


DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_students' AND column_name = 'advance_balance'
  ) THEN
    ALTER TABLE public.school_students
      ADD COLUMN advance_balance numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_balance >= 0);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'advance_credited'
  ) THEN
    ALTER TABLE public.school_fee_payments
      ADD COLUMN advance_credited numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_credited >= 0);
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'advance_applied'
  ) THEN
    ALTER TABLE public.school_fee_payments
      ADD COLUMN advance_applied numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_applied >= 0);
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric);
CREATE OR REPLACE FUNCTION public.record_fee_payment(
  p_student_id uuid,
  p_amount numeric DEFAULT NULL,
  p_method text DEFAULT 'cash',
  p_payment_date date DEFAULT NULL,
  p_remarks text DEFAULT NULL,
  p_receipt_number text DEFAULT NULL,
  p_challan_number text DEFAULT NULL,
  p_source text DEFAULT 'manual',
  p_due_fee numeric DEFAULT NULL,
  p_fine numeric DEFAULT 0,
  p_concession numeric DEFAULT 0,
  p_discount numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_challan public.school_fee_challans%ROWTYPE;
  v_method text;
  v_source text;
  v_receipt text;
  v_payment_date date;
  v_amount numeric(10,2);
  v_balance numeric(10,2);
  v_new_balance numeric(10,2);
  v_payment_id uuid;
  v_challan_id uuid;
  v_paid numeric(10,2);
  v_remaining numeric(10,2);
  v_status text;
  v_due numeric(10,2);
  v_fine numeric(10,2);
  v_concession numeric(10,2);
  v_discount numeric(10,2);
  v_payable numeric(10,2);
  v_advance numeric(10,2);
  v_advance_applied numeric(10,2) := 0;
  v_advance_credited numeric(10,2) := 0;
  v_new_advance numeric(10,2);
  v_cash_to_dues numeric(10,2);
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_source := lower(btrim(coalesce(p_source, 'manual')));
  IF v_source NOT IN ('manual', 'scan') THEN
    v_source := 'manual';
  END IF;
  IF btrim(coalesce(p_challan_number, '')) <> '' THEN
    v_challan_id := public.resolve_fee_challan(p_challan_number);
    IF v_challan_id IS NULL THEN
      RAISE EXCEPTION 'No fee challan matches that code';
    END IF;
    SELECT * INTO v_challan FROM public.school_fee_challans WHERE id = v_challan_id;
    IF v_challan.student_id <> p_student_id THEN
      RAISE EXCEPTION 'That challan belongs to a different student';
    END IF;
    v_paid := coalesce((
      SELECT sum(amount) FROM public.school_fee_payments
      WHERE challan_id = v_challan_id AND voided = false
    ), 0);
    v_remaining := greatest(0, coalesce(v_challan.total, 0) - v_paid);
  END IF;
  v_amount := p_amount;
  IF v_amount IS NULL THEN
    IF v_challan_id IS NULL THEN
      RAISE EXCEPTION 'Enter an amount greater than zero';
    END IF;
    IF v_remaining <= 0 THEN
      RAISE EXCEPTION 'That challan is already fully paid';
    END IF;
    v_amount := v_remaining;
  END IF;
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'Enter an amount greater than zero';
  END IF;
  IF v_amount > 1000000 THEN
    RAISE EXCEPTION 'That amount is larger than this form accepts';
  END IF;
  v_method := lower(btrim(coalesce(p_method, '')));
  IF v_method NOT IN ('cash', 'bank', 'online') THEN
    RAISE EXCEPTION 'Choose a payment method';
  END IF;
  v_payment_date := coalesce(p_payment_date, CURRENT_DATE);
  IF v_payment_date > CURRENT_DATE THEN
    RAISE EXCEPTION 'The payment date cannot be in the future';
  END IF;
  v_receipt := nullif(btrim(coalesce(p_receipt_number, '')), '');
  IF v_receipt IS NULL THEN
    v_receipt := 'RCPT-' || to_char(v_payment_date, 'YYMMDD') || '-'
      || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
  END IF;
  IF length(v_receipt) > 40 THEN
    RAISE EXCEPTION 'That receipt number is too long';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_fee_payments WHERE receipt_number = v_receipt) THEN
    RAISE EXCEPTION 'That receipt number is already used';
  END IF;
  v_fine := greatest(coalesce(p_fine, 0), 0);
  v_concession := greatest(coalesce(p_concession, 0), 0);
  v_discount := greatest(coalesce(p_discount, 0), 0);
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_balance := coalesce(v_student.fee_balance, 0);
  v_advance := coalesce(v_student.advance_balance, 0);
  v_due := greatest(coalesce(p_due_fee, v_balance), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);
  -- Step 1: Apply existing advance balance to reduce the dues first.
  -- If the student holds an advance and owes a balance, the advance covers
  -- as much of the payable as it can. The applied amount never exceeds either
  -- the advance held or the payable owed.
  IF v_advance > 0 AND v_balance > 0 THEN
    v_advance_applied := least(v_advance, v_balance, v_payable);
    v_advance := v_advance - v_advance_applied;
    v_balance := greatest(0, v_balance - v_advance_applied);
  END IF;
  -- Step 2: Determine how much of the cash received goes to dues vs advance.
  -- After the advance is applied, the remaining payable is what the cash must
  -- cover. If cash exceeds the remaining payable, the surplus is credited to
  -- the advance balance.
  v_cash_to_dues := least(v_amount, v_balance);
  v_advance_credited := greatest(0, v_amount - v_cash_to_dues);
  v_new_balance := greatest(0, v_balance - v_cash_to_dues);
  v_new_advance := v_advance + v_advance_credited;
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee,
    advance_credited, advance_applied
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable,
    v_advance_credited, v_advance_applied
  )
  RETURNING id INTO v_payment_id;
  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_student.id, 'payment', v_amount, v_new_balance);
  UPDATE public.school_students
    SET fee_balance = v_new_balance, advance_balance = v_new_advance
    WHERE id = v_student.id;
  IF v_challan_id IS NOT NULL THEN
    v_paid := coalesce((
      SELECT sum(amount) FROM public.school_fee_payments
      WHERE challan_id = v_challan_id AND voided = false
    ), 0);
    v_status := CASE
      WHEN v_paid >= coalesce(v_challan.total, 0) THEN 'paid'
      WHEN v_paid > 0 THEN 'partial'
      ELSE 'unpaid'
    END;
    UPDATE public.school_fee_challans SET status = v_status WHERE id = v_challan_id;
  END IF;
  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'receipt_number', v_receipt,
    'amount', v_amount,
    'due_fee', v_due,
    'fine_amount', v_fine,
    'concession', v_concession,
    'discount', v_discount,
    'payable_fee', v_payable,
    'balance_after', v_new_balance,
    'advance_balance', v_new_advance,
    'advance_applied', v_advance_applied,
    'advance_credited', v_advance_credited,
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status
  );
END $function$;
REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) TO authenticated;
CREATE OR REPLACE FUNCTION public.apply_advance_to_challan(
  p_student_id uuid,
  p_amount numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_advance numeric(10,2);
  v_applied numeric(10,2);
  v_fee_balance numeric(10,2);
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF coalesce(p_amount, 0) <= 0 THEN
    RETURN jsonb_build_object('applied', 0, 'advance_balance', 0, 'fee_balance', null);
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_advance := coalesce(v_student.advance_balance, 0);
  v_fee_balance := coalesce(v_student.fee_balance, 0);
  -- Apply the advance to reduce the student's fee balance by up to the advance amount
  -- or the requested amount, whichever is smaller.
  v_applied := least(v_advance, p_amount, v_fee_balance);
  IF v_applied > 0 THEN
    v_advance := v_advance - v_applied;
    v_fee_balance := greatest(0, v_fee_balance - v_applied);
    UPDATE public.school_students
      SET advance_balance = v_advance, fee_balance = v_fee_balance
      WHERE id = v_student.id;
    -- Record the deduction as a transaction so the ledger shows it.
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_student.id, 'advance_deduction', v_applied, v_fee_balance);
  END IF;
  RETURN jsonb_build_object(
    'applied', v_applied,
    'advance_balance', v_advance,
    'fee_balance', v_fee_balance
  );
END $function$;
REVOKE EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric) TO authenticated;
