/*
# Staff QR Attendance — scan-based check-in / check-out

1. Purpose
   Adds a server-side function that processes a scanned QR/barcode for a staff member.
   The first scan of the day records a check-in time and auto-marks the staff member
   "Late" if the check-in happens after the school's configured opening time, otherwise
   "Present". A second scan later in the day records the check-out time. The function
   is idempotent — scanning a card that already has both check-in and check-out returns
   a friendly "already done" message rather than overwriting anything.

   A second helper, `qr_staff_payload`, returns the opaque text that is encoded on the
   printed staff ID card, matching the format the scanner reads.

2. New / Modified Functions
   - `qr_staff_payload(p_user_id uuid) → text`
     Returns `'SD1|ST|' || p_user_id`. Matches the client-side `staffQrValue()`.

   - `scan_staff_check_in(p_code text) → jsonb`  (SECURITY DEFINER, search_path = public)
     Guards: `auth.uid()` must be non-null and the caller's role must be one of
     admin, accountant, or teacher. Accepts the full payload `SD1|ST|<uuid>` or a
     bare uuid (assumed to be a staff member).
     - Looks up the staff member in `user_profiles` (roles: admin, teacher,
       office_assistant, accountant, support_staff). Returns `unknown_code` if not
       found.
     - Reads `school_opening_time` from `school_system_settings` (default '08:00').
     - If no attendance row exists for today: inserts one with
       `status = 'late'` if `now()::time > opening_time`, else `'present'`;
       sets `check_in_at = now()`.
     - If a row exists with `check_out_at` null: sets `check_out_at = now()`
       (check-out).
     - If a row exists with both check-in and check-out: returns
       `{ok: false, action: 'already_done', message: '...'}`.
     - Returns `{ok, staff_user_id, staff_name, staff_role, status, check_in_at,
       check_out_at, action, message}`.

3. Security
   Both functions are SECURITY DEFINER with `SET search_path = 'public'`.
   `REVOKE EXECUTE ... FROM PUBLIC, anon` then `GRANT EXECUTE ... TO authenticated`
   and `TO service_role`.

4. Important Notes
   - The function never overwrites a richer existing record (e.g. a manually set
     "absent" or "leave" status). It only inserts when no row exists, and only
     updates `check_out_at` when a row exists without it.
   - The opening time is read live from settings, so a change to
     `school_opening_time` takes effect immediately.
*/

-- ---------------------------------------------------------------------------
-- qr_staff_payload — the text encoded on a staff ID card's QR code
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.qr_staff_payload(p_user_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
  SELECT 'SD1|ST|' || p_user_id::text;
$$;

-- ---------------------------------------------------------------------------
-- scan_staff_check_in — process a scanned staff QR/barcode for check-in/out
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- Grants: revoke from PUBLIC/anon, grant to authenticated + service_role
-- ---------------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.qr_staff_payload(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.qr_staff_payload(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qr_staff_payload(uuid) TO service_role;

REVOKE EXECUTE ON FUNCTION public.scan_staff_check_in(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.scan_staff_check_in(text) TO service_role;
