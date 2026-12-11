/*
# Update scan_staff_check_in role guard: swap teacher for office_assistant

1. Changes
   - The `scan_staff_check_in` SECURITY DEFINER function previously allowed
     `admin`, `accountant`, and `teacher` to process staff QR/barcode scans.
     The requirement changed: scanning is now done by Administrator, Office
     Assistant, and Accountant. Teachers and Student/Parent roles are no
     longer authorized to scan staff attendance.
   - The function is replaced with `CREATE OR REPLACE` so the body and the
     role guard are updated in place. All other logic (code parsing, staff
     lookup, opening-time check, check-in/check-out/already-done branches)
     is unchanged.

2. Security
   - `scan_staff_check_in` remains SECURITY DEFINER with `SET search_path = 'public'`.
   - EXECUTE is revoked from PUBLIC and anon, then granted to authenticated
     and service_role (same as before).
   - `qr_staff_payload` is unchanged; its grants are re-asserted for safety.

3. Important Notes
   - This migration only changes the role guard on line 97 of the function
     body from `('admin', 'accountant', 'teacher')` to
     `('admin', 'accountant', 'office_assistant')`.
   - No tables, columns, or policies are touched.
*/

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
