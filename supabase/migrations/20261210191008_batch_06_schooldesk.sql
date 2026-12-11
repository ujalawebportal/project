ALTER TABLE public.school_institution_profile
  ADD COLUMN IF NOT EXISTS school_latitude double precision,
  ADD COLUMN IF NOT EXISTS school_longitude double precision,
  ADD COLUMN IF NOT EXISTS attendance_radius_m integer NOT NULL DEFAULT 100;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_institution_profile_geo_check'
  ) THEN
    ALTER TABLE public.school_institution_profile
      ADD CONSTRAINT school_institution_profile_geo_check CHECK (
        (school_latitude IS NULL OR (school_latitude >= -90 AND school_latitude <= 90))
        AND (school_longitude IS NULL OR (school_longitude >= -180 AND school_longitude <= 180))
      );
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_institution_profile_radius_check'
  ) THEN
    ALTER TABLE public.school_institution_profile
      ADD CONSTRAINT school_institution_profile_radius_check
      CHECK (attendance_radius_m >= 10 AND attendance_radius_m <= 5000);
  END IF;
END $$;
ALTER TABLE public.school_staff_attendance
  ADD COLUMN IF NOT EXISTS check_in_at timestamptz,
  ADD COLUMN IF NOT EXISTS check_in_lat double precision,
  ADD COLUMN IF NOT EXISTS check_in_lng double precision,
  ADD COLUMN IF NOT EXISTS check_in_distance_m double precision,
  ADD COLUMN IF NOT EXISTS check_in_inside boolean,
  ADD COLUMN IF NOT EXISTS check_out_at timestamptz,
  ADD COLUMN IF NOT EXISTS check_out_lat double precision,
  ADD COLUMN IF NOT EXISTS check_out_lng double precision,
  ADD COLUMN IF NOT EXISTS check_out_distance_m double precision,
  ADD COLUMN IF NOT EXISTS check_out_inside boolean;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_staff_attendance_geo_check'
  ) THEN
    ALTER TABLE public.school_staff_attendance
      ADD CONSTRAINT school_staff_attendance_geo_check CHECK (
        (check_in_lat IS NULL OR (check_in_lat >= -90 AND check_in_lat <= 90))
        AND (check_in_lng IS NULL OR (check_in_lng >= -180 AND check_in_lng <= 180))
        AND (check_out_lat IS NULL OR (check_out_lat >= -90 AND check_out_lat <= 90))
        AND (check_out_lng IS NULL OR (check_out_lng >= -180 AND check_out_lng <= 180))
      );
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_staff_attendance_distance_check'
  ) THEN
    ALTER TABLE public.school_staff_attendance
      ADD CONSTRAINT school_staff_attendance_distance_check CHECK (
        (check_in_distance_m IS NULL OR check_in_distance_m >= 0)
        AND (check_out_distance_m IS NULL OR check_out_distance_m >= 0)
      );
  END IF;
END $$;
COMMENT ON COLUMN public.school_staff_attendance.check_in_at IS
  'When the staff member checked themselves in. NULL for days recorded only by the school office.';
COMMENT ON COLUMN public.school_staff_attendance.check_in_distance_m IS
  'Metres between the check-in location and the school gate. NULL when either location is unknown.';
COMMENT ON COLUMN public.school_staff_attendance.check_in_inside IS
  'True when the check-in happened within the allowed radius, false when outside, NULL when the distance is unknown.';
CREATE OR REPLACE FUNCTION public.is_staff_member()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('teacher', 'office_assistant', 'accountant', 'support_staff')
      AND status = 'active'
  );
$$;
CREATE OR REPLACE FUNCTION public.school_geofence_distance_m(
  p_lat double precision,
  p_lng double precision
)
RETURNS double precision
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_lat IS NULL OR p_lng IS NULL THEN NULL
    WHEN school_latitude IS NULL OR school_longitude IS NULL THEN NULL
    ELSE 6371000 * 2 * asin(sqrt(
      power(sin(radians((p_lat - school_latitude) / 2)), 2)
      + cos(radians(school_latitude)) * cos(radians(p_lat))
        * power(sin(radians((p_lng - school_longitude) / 2)), 2)
    ))
  END
  FROM public.school_institution_profile
  WHERE id = 'default';
$$;
REVOKE ALL ON FUNCTION public.is_staff_member() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.school_geofence_distance_m(double precision, double precision) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.staff_self_check_in(
  p_lat double precision,
  p_lng double precision
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_existing public.school_staff_attendance%ROWTYPE;
  v_has_row boolean;
  v_lat double precision;
  v_lng double precision;
  v_radius integer;
  v_distance double precision;
  v_inside boolean;
  v_check_in_at timestamptz;
  v_message text;
BEGIN
  IF v_uid IS NULL OR NOT public.is_staff_member() THEN
    RETURN jsonb_build_object('ok', false, 'message', 'Only an active staff member can check in.');
  END IF;
  v_lat := CASE WHEN p_lat BETWEEN -90 AND 90 THEN p_lat ELSE NULL END;
  v_lng := CASE WHEN p_lng BETWEEN -180 AND 180 THEN p_lng ELSE NULL END;
  SELECT * INTO v_existing
  FROM public.school_staff_attendance
  WHERE staff_user_id = v_uid AND attendance_date = CURRENT_DATE;
  v_has_row := FOUND;
  -- The school office's own record of the day must never be overwritten by a
  -- self check-in. A row that already carries a check-in (or was written by this
  -- same person) is fair game, because it is that person's own record.
  IF v_has_row
     AND v_existing.check_in_at IS NULL
     AND v_existing.marked_by IS DISTINCT FROM v_uid THEN
    RETURN jsonb_build_object(
      'ok', false,
      'message', 'The school office has already recorded your attendance for today.'
    );
  END IF;
  v_distance := public.school_geofence_distance_m(v_lat, v_lng);
  SELECT COALESCE(attendance_radius_m, 100) INTO v_radius
  FROM public.school_institution_profile WHERE id = 'default';
  v_radius := COALESCE(v_radius, 100);
  v_inside := CASE WHEN v_distance IS NULL THEN NULL ELSE v_distance <= v_radius END;
  v_check_in_at := COALESCE(v_existing.check_in_at, now());
  INSERT INTO public.school_staff_attendance (
    staff_user_id, attendance_date, status,
    check_in_at, check_in_lat, check_in_lng, check_in_distance_m, check_in_inside,
    marked_by, updated_at
  ) VALUES (
    v_uid, CURRENT_DATE, 'present',
    v_check_in_at, v_lat, v_lng, v_distance, v_inside,
    v_uid, now()
  )
  ON CONFLICT (staff_user_id, attendance_date) DO UPDATE SET
    -- A day that already exists keeps its status and its original check-in
    -- details; only a brand-new day is stored as "present".
    status = public.school_staff_attendance.status,
    check_in_at = COALESCE(public.school_staff_attendance.check_in_at, EXCLUDED.check_in_at),
    check_in_lat = COALESCE(public.school_staff_attendance.check_in_lat, EXCLUDED.check_in_lat),
    check_in_lng = COALESCE(public.school_staff_attendance.check_in_lng, EXCLUDED.check_in_lng),
    check_in_distance_m = COALESCE(public.school_staff_attendance.check_in_distance_m, EXCLUDED.check_in_distance_m),
    check_in_inside = COALESCE(public.school_staff_attendance.check_in_inside, EXCLUDED.check_in_inside),
    marked_by = COALESCE(public.school_staff_attendance.marked_by, EXCLUDED.marked_by),
    updated_at = now();
  IF v_distance IS NULL THEN
    v_message := 'Checked in at ' || to_char(v_check_in_at, 'HH24:MI')
      || '. Location was not recorded.';
  ELSIF v_inside THEN
    v_message := 'Checked in at ' || to_char(v_check_in_at, 'HH24:MI')
      || ' — inside school (' || round(v_distance)::text || ' m away).';
  ELSE
    v_message := 'Checked in at ' || to_char(v_check_in_at, 'HH24:MI')
      || ' — outside school (' || round(v_distance)::text || ' m away).';
  END IF;
  RETURN jsonb_build_object(
    'ok', true,
    'message', v_message,
    'distance_m', v_distance,
    'inside', v_inside,
    'check_in_at', v_check_in_at,
    'check_out_at', NULL
  );
END;
$$;
CREATE OR REPLACE FUNCTION public.staff_self_check_out(
  p_lat double precision,
  p_lng double precision
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_existing public.school_staff_attendance%ROWTYPE;
  v_has_row boolean;
  v_lat double precision;
  v_lng double precision;
  v_radius integer;
  v_distance double precision;
  v_inside boolean;
  v_check_out_at timestamptz;
  v_message text;
BEGIN
  IF v_uid IS NULL OR NOT public.is_staff_member() THEN
    RETURN jsonb_build_object('ok', false, 'message', 'Only an active staff member can check out.');
  END IF;
  SELECT * INTO v_existing
  FROM public.school_staff_attendance
  WHERE staff_user_id = v_uid AND attendance_date = CURRENT_DATE;
  v_has_row := FOUND;
  IF NOT v_has_row OR v_existing.check_in_at IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'message', 'Check in first, then check out at the end of the day.');
  END IF;
  IF v_existing.check_out_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', false, 'message', 'You have already checked out today.');
  END IF;
  v_lat := CASE WHEN p_lat BETWEEN -90 AND 90 THEN p_lat ELSE NULL END;
  v_lng := CASE WHEN p_lng BETWEEN -180 AND 180 THEN p_lng ELSE NULL END;
  v_distance := public.school_geofence_distance_m(v_lat, v_lng);
  SELECT COALESCE(attendance_radius_m, 100) INTO v_radius
  FROM public.school_institution_profile WHERE id = 'default';
  v_radius := COALESCE(v_radius, 100);
  v_inside := CASE WHEN v_distance IS NULL THEN NULL ELSE v_distance <= v_radius END;
  v_check_out_at := now();
  UPDATE public.school_staff_attendance SET
    check_out_at = v_check_out_at,
    check_out_lat = v_lat,
    check_out_lng = v_lng,
    check_out_distance_m = v_distance,
    check_out_inside = v_inside,
    updated_at = now()
  WHERE staff_user_id = v_uid AND attendance_date = CURRENT_DATE;
  IF v_distance IS NULL THEN
    v_message := 'Checked out at ' || to_char(v_check_out_at, 'HH24:MI')
      || '. Location was not recorded.';
  ELSIF v_inside THEN
    v_message := 'Checked out at ' || to_char(v_check_out_at, 'HH24:MI')
      || ' — inside school (' || round(v_distance)::text || ' m away).';
  ELSE
    v_message := 'Checked out at ' || to_char(v_check_out_at, 'HH24:MI')
      || ' — outside school (' || round(v_distance)::text || ' m away).';
  END IF;
  RETURN jsonb_build_object(
    'ok', true,
    'message', v_message,
    'distance_m', v_distance,
    'inside', v_inside,
    'check_in_at', v_existing.check_in_at,
    'check_out_at', v_check_out_at
  );
END;
$$;
REVOKE ALL ON FUNCTION public.staff_self_check_in(double precision, double precision) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.staff_self_check_out(double precision, double precision) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_self_check_in(double precision, double precision) TO authenticated;
GRANT EXECUTE ON FUNCTION public.staff_self_check_out(double precision, double precision) TO authenticated;
COMMENT ON TABLE public.school_staff_attendance IS
  'One daily attendance record per staff login. Written by administrators, or by the staff member themselves through staff_self_check_in / staff_self_check_out for today only; readable by any active staff member.';
COMMENT ON COLUMN public.school_institution_profile.attendance_radius_m IS
  'How many metres from the saved school location still count as "inside school" for staff check-in.';


ALTER TABLE public.school_staff_leave_requests
  DROP CONSTRAINT IF EXISTS school_staff_leave_requests_leave_type_check;
ALTER TABLE public.school_staff_leave_requests
  ADD CONSTRAINT school_staff_leave_requests_leave_type_check
  CHECK (leave_type IN ('casual', 'sick', 'half_day', 'annual', 'unpaid', 'maternity', 'other'));
CREATE OR REPLACE FUNCTION public.staff_leave_dates(
  p_start_date date,
  p_end_date date
)
RETURNS date[]
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_start_date IS NULL OR p_end_date IS NULL OR p_end_date < p_start_date THEN ARRAY[]::date[]
    ELSE ARRAY(
      SELECT generate_series(p_start_date, p_end_date, interval '1 day')::date
    )
  END;
$$;
CREATE OR REPLACE FUNCTION public.staff_leave_sync_attendance(
  p_staff_user_id uuid,
  p_start_date date,
  p_end_date date,
  p_leave_type text,
  p_status text,
  p_note text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_dates date[];
  v_note text;
  v_written integer := 0;
BEGIN
  IF p_staff_user_id IS NULL THEN
    RETURN 0;
  END IF;
  v_dates := public.staff_leave_dates(p_start_date, p_end_date);
  IF array_length(v_dates, 1) IS NULL THEN
    RETURN 0;
  END IF;
  IF p_status = 'approved' AND p_leave_type <> 'half_day' THEN
    v_note := 'Approved ' || replace(coalesce(p_leave_type, 'other'), '_', ' ') || ' leave'
              || CASE WHEN nullif(btrim(coalesce(p_note, '')), '') IS NULL
                      THEN '' ELSE ' — ' || btrim(p_note) END;
    INSERT INTO public.school_staff_attendance
      (staff_user_id, attendance_date, status, note, marked_by, updated_at)
    SELECT p_staff_user_id, day, 'leave', v_note, v_actor, now()
    FROM unnest(v_dates) AS day
    ON CONFLICT (staff_user_id, attendance_date) DO NOTHING;
    GET DIAGNOSTICS v_written = ROW_COUNT;
  ELSE
    -- Only the rows this approval created are cleared: a day the office recorded
    -- before the approval, or a check-in made by the staff member themselves, stays.
    DELETE FROM public.school_staff_attendance
    WHERE staff_user_id = p_staff_user_id
      AND attendance_date = ANY (v_dates)
      AND status = 'leave'
      AND check_in_at IS NULL
      AND (marked_by IS NOT DISTINCT FROM v_actor);
    GET DIAGNOSTICS v_written = ROW_COUNT;
  END IF;
  RETURN v_written;
END;
$$;
CREATE OR REPLACE FUNCTION public.staff_unpaid_leave_days(
  p_staff_user_id uuid,
  p_period_month date
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(sum(
           card_day.span
         ), 0)::integer
  FROM public.school_staff_leave_requests r
  CROSS JOIN LATERAL (
    SELECT (least(r.end_date, (date_trunc('month', p_period_month) + interval '1 month - 1 day')::date)
          - greatest(r.start_date, date_trunc('month', p_period_month)::date)
          + 1) AS span
  ) AS card_day
  WHERE r.staff_user_id = p_staff_user_id
    AND r.leave_type = 'unpaid'
    AND r.status = 'approved'
    AND r.start_date <= (date_trunc('month', p_period_month) + interval '1 month - 1 day')::date
    AND r.end_date >= date_trunc('month', p_period_month)::date
    AND card_day.span > 0;
$$;
REVOKE ALL ON FUNCTION public.staff_leave_dates(date, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.staff_leave_sync_attendance(uuid, date, date, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.staff_unpaid_leave_days(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_unpaid_leave_days(uuid, date) TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_apply_for_leave(
  p_leave_type text,
  p_start_date date,
  p_end_date date,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.school_staff_leave_requests;
  v_type text := coalesce(nullif(btrim(p_leave_type), ''), 'casual');
BEGIN
  IF v_uid IS NULL OR NOT public.is_staff_member() THEN
    RAISE EXCEPTION 'Only an active staff member can apply for leave';
  END IF;
  IF p_start_date IS NULL OR p_end_date IS NULL THEN
    RAISE EXCEPTION 'Enter both the from and to dates';
  END IF;
  IF p_end_date < p_start_date THEN
    RAISE EXCEPTION 'The to date cannot be before the from date';
  END IF;
  IF v_type NOT IN ('casual', 'sick', 'half_day', 'annual', 'unpaid', 'maternity', 'other') THEN
    RAISE EXCEPTION 'Choose a valid leave type';
  END IF;
  INSERT INTO public.school_staff_leave_requests
    (staff_user_id, leave_type, start_date, end_date, reason)
  VALUES
    (v_uid, v_type, p_start_date, p_end_date, nullif(btrim(coalesce(p_reason, '')), ''))
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_save_staff_leave(
  p_id uuid,
  p_staff_user_id uuid,
  p_leave_type text,
  p_start_date date,
  p_end_date date,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.school_staff_leave_requests;
  v_type text := coalesce(nullif(btrim(p_leave_type), ''), 'casual');
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can record staff leave';
  END IF;
  IF p_staff_user_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE id = p_staff_user_id) THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF p_start_date IS NULL OR p_end_date IS NULL THEN
    RAISE EXCEPTION 'Enter both the from and to dates';
  END IF;
  IF p_end_date < p_start_date THEN
    RAISE EXCEPTION 'The to date cannot be before the from date';
  END IF;
  IF v_type NOT IN ('casual', 'sick', 'half_day', 'annual', 'unpaid', 'maternity', 'other') THEN
    RAISE EXCEPTION 'Choose a valid leave type';
  END IF;
  IF p_id IS NULL THEN
    INSERT INTO public.school_staff_leave_requests
      (staff_user_id, leave_type, start_date, end_date, reason)
    VALUES
      (p_staff_user_id, v_type, p_start_date, p_end_date, nullif(btrim(coalesce(p_reason, '')), ''))
    RETURNING * INTO v_row;
  ELSE
    -- Editing a request sends it back for approval, so an approval never silently
    -- covers dates the administrator did not actually agree to. Any "On leave" days
    -- the old approval created are cleared at the same time.
    UPDATE public.school_staff_leave_requests
       SET staff_user_id = p_staff_user_id,
           leave_type = v_type,
           start_date = p_start_date,
           end_date = p_end_date,
           reason = nullif(btrim(coalesce(p_reason, '')), ''),
           status = 'pending',
           decided_by = NULL,
           decided_at = NULL,
           decision_note = NULL
     WHERE id = p_id
    RETURNING * INTO v_row;
    IF v_row.id IS NULL THEN
      RAISE EXCEPTION 'That leave request could not be found';
    END IF;
    PERFORM public.staff_leave_sync_attendance(
      v_row.staff_user_id, v_row.start_date, v_row.end_date,
      v_row.leave_type, 'pending', NULL
    );
  END IF;
  RETURN to_jsonb(v_row);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_set_staff_leave_status(
  p_id uuid,
  p_status text,
  p_note text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.school_staff_leave_requests;
  v_before public.school_staff_leave_requests;
  v_status text := btrim(coalesce(p_status, ''));
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_marked integer := 0;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can approve staff leave';
  END IF;
  IF v_status NOT IN ('pending', 'approved', 'rejected', 'cancelled') THEN
    RAISE EXCEPTION 'Choose a valid leave decision';
  END IF;
  SELECT * INTO v_before FROM public.school_staff_leave_requests WHERE id = p_id;
  IF v_before.id IS NULL THEN
    RAISE EXCEPTION 'That leave request could not be found';
  END IF;
  -- The attendance rows are cleared first, using the dates and the decision that were
  -- on the record before this call, so a changed range or a reversal is cleaned up
  -- before the new decision is written.
  IF v_before.status = 'approved' THEN
    PERFORM public.staff_leave_sync_attendance(
      v_before.staff_user_id, v_before.start_date, v_before.end_date,
      v_before.leave_type, 'pending', NULL
    );
  END IF;
  UPDATE public.school_staff_leave_requests
     SET status = v_status,
         decided_by = CASE WHEN v_status = 'pending' THEN NULL ELSE auth.uid() END,
         decided_at = CASE WHEN v_status = 'pending' THEN NULL ELSE now() END,
         decision_note = v_note
   WHERE id = p_id
  RETURNING * INTO v_row;
  IF v_status = 'approved' THEN
    v_marked := public.staff_leave_sync_attendance(
      v_row.staff_user_id, v_row.start_date, v_row.end_date,
      v_row.leave_type, 'approved', v_note
    );
  END IF;
  RETURN to_jsonb(v_row) || jsonb_build_object('attendance_days_marked', v_marked);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.staff_apply_for_leave(text, date, date, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_leave(uuid, uuid, text, date, date, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_set_staff_leave_status(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_apply_for_leave(text, date, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_leave(uuid, uuid, text, date, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_leave_status(uuid, text, text) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_class_names (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL UNIQUE,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.school_section_names (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  section_name text NOT NULL UNIQUE,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_class_names ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_section_names ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_names TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_section_names TO authenticated;
DROP POLICY IF EXISTS "Staff can read class names" ON public.school_class_names;
CREATE POLICY "Staff can read class names"
ON public.school_class_names FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Admins can add class names" ON public.school_class_names;
CREATE POLICY "Admins can add class names"
ON public.school_class_names FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can update class names" ON public.school_class_names;
CREATE POLICY "Admins can update class names"
ON public.school_class_names FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can delete class names" ON public.school_class_names;
CREATE POLICY "Admins can delete class names"
ON public.school_class_names FOR DELETE
TO authenticated
USING (public.is_admin());
DROP POLICY IF EXISTS "Staff can read section names" ON public.school_section_names;
CREATE POLICY "Staff can read section names"
ON public.school_section_names FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Admins can add section names" ON public.school_section_names;
CREATE POLICY "Admins can add section names"
ON public.school_section_names FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can update section names" ON public.school_section_names;
CREATE POLICY "Admins can update section names"
ON public.school_section_names FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can delete section names" ON public.school_section_names;
CREATE POLICY "Admins can delete section names"
ON public.school_section_names FOR DELETE
TO authenticated
USING (public.is_admin());
INSERT INTO public.school_class_names (class_name, sort_order)
SELECT 'Class ' || number, number
FROM generate_series(1, 10) AS number
ON CONFLICT (class_name) DO NOTHING;
INSERT INTO public.school_section_names (section_name, sort_order)
SELECT t.name, t.position::integer
FROM unnest(ARRAY['A', 'B', 'C', 'D']) WITH ORDINALITY AS t(name, position)
ON CONFLICT (section_name) DO NOTHING;
INSERT INTO public.school_class_names (class_name, sort_order)
SELECT DISTINCT btrim(name), 1000 + row_number() OVER (ORDER BY btrim(name))
FROM (
  SELECT class_name AS name FROM public.school_students WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT admitted_in_class FROM public.school_students WHERE nullif(btrim(coalesce(admitted_in_class, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_sections WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_staff_subject_assignments WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_timetables WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_exam_subjects WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_fee_structures WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
) AS used
ON CONFLICT (class_name) DO NOTHING;
INSERT INTO public.school_section_names (section_name, sort_order)
SELECT DISTINCT btrim(name), 1000 + row_number() OVER (ORDER BY btrim(name))
FROM (
  SELECT section_name AS name FROM public.school_students WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT section_name FROM public.school_sections WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT section_name FROM public.school_timetables WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
) AS used
ON CONFLICT (section_name) DO NOTHING;
CREATE OR REPLACE FUNCTION public.school_class_usage()
RETURNS TABLE (class_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT name,
         (SELECT count(*) FROM public.school_students s
           WHERE btrim(coalesce(s.class_name, '')) = name
              OR btrim(coalesce(s.admitted_in_class, '')) = name
              OR btrim(coalesce(s.leaving_class, '')) = name),
         (SELECT count(*) FROM public.school_sections x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_staff_subject_assignments x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_timetables x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_exam_subjects x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_fee_structures x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_homework x WHERE btrim(coalesce(x.class_name, '')) = name)
  FROM (
    SELECT btrim(class_name) AS name FROM public.school_class_names
  ) AS names;
$$;
CREATE OR REPLACE FUNCTION public.school_section_usage()
RETURNS TABLE (section_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT name,
         (SELECT count(*) FROM public.school_students s
           WHERE btrim(coalesce(s.section_name, '')) = name),
         (SELECT count(*) FROM public.school_sections x WHERE btrim(coalesce(x.section_name, '')) = name)
       + (SELECT count(*) FROM public.school_timetables x WHERE btrim(coalesce(x.section_name, '')) = name)
       + (SELECT count(*) FROM public.school_homework x WHERE btrim(coalesce(x.section_name, '')) = name)
  FROM (
    SELECT btrim(section_name) AS name FROM public.school_section_names
  ) AS names;
$$;
REVOKE ALL ON FUNCTION public.school_class_usage() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.school_section_usage() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.school_class_usage() TO authenticated;
GRANT EXECUTE ON FUNCTION public.school_section_usage() TO authenticated;
CREATE OR REPLACE FUNCTION public.rename_school_class(p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename classes';
  END IF;
  IF v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the class name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('class_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_from) THEN
    RAISE EXCEPTION 'That class is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_to AND btrim(class_name) <> v_from) THEN
    RAISE EXCEPTION 'A class with that name already exists';
  END IF;
  UPDATE public.school_students SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_students SET admitted_in_class = v_to WHERE btrim(coalesce(admitted_in_class, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_students SET leaving_class = v_to WHERE btrim(coalesce(leaving_class, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_sections SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_staff_subject_assignments SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_timetables SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_exam_subjects SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_exam_marks SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_structures SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_challans SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework_alerts SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_absentee_queue SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_sms_log SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_class_off_days SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_class_names SET class_name = v_to WHERE btrim(class_name) = v_from;
  RETURN jsonb_build_object('class_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;
CREATE OR REPLACE FUNCTION public.rename_school_section(p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename sections';
  END IF;
  IF v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('section_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_section_names WHERE btrim(section_name) = v_from) THEN
    RAISE EXCEPTION 'That section is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_section_names WHERE btrim(section_name) = v_to AND btrim(section_name) <> v_from) THEN
    RAISE EXCEPTION 'A section with that name already exists';
  END IF;
  UPDATE public.school_students SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_sections SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_timetables SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework_alerts SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_absentee_queue SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_sms_log SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_challans SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_section_names SET section_name = v_to WHERE btrim(section_name) = v_from;
  RETURN jsonb_build_object('section_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;
CREATE OR REPLACE FUNCTION public.set_school_class_order(p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder classes';
  END IF;
  UPDATE public.school_class_names c
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(c.class_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('updated', v_count);
END;
$$;
CREATE OR REPLACE FUNCTION public.set_school_section_order(p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder sections';
  END IF;
  UPDATE public.school_section_names s
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(s.section_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('updated', v_count);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.rename_school_class(text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rename_school_section(text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_school_class_order(text[]) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_school_section_order(text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_school_class(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rename_school_section(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_school_class_order(text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_school_section_order(text[]) TO authenticated;


ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS body text;
ALTER TABLE public.school_staff_certificates
  DROP CONSTRAINT IF EXISTS school_staff_certificates_certificate_type_check;
ALTER TABLE public.school_staff_certificates
  ADD CONSTRAINT school_staff_certificates_certificate_type_check
  CHECK (certificate_type = ANY (ARRAY[
    'experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other'
  ]));
CREATE UNIQUE INDEX IF NOT EXISTS school_staff_certificates_reference_no_key
  ON public.school_staff_certificates (reference_no);
CREATE OR REPLACE FUNCTION public.next_staff_certificate_reference(p_year int DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_year int := COALESCE(p_year, EXTRACT(YEAR FROM CURRENT_DATE)::int);
  v_prefix text := 'TUS-CERT-' || v_year::text || '-';
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
    INTO v_next
  FROM public.school_staff_certificates
  WHERE reference_no ~ ('^' || v_prefix || '[0-9]+$');
  RETURN v_prefix || lpad(v_next::text, 3, '0');
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_issue_staff_certificate(
  p_staff_user_id uuid,
  p_certificate_type text,
  p_purpose text,
  p_reference_no text,
  p_issued_on date,
  p_remarks text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_staff_certificates;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'experience');
  v_person public.user_profiles;
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_reference text := nullif(btrim(coalesce(p_reference_no, '')), '');
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT * INTO v_person FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_person.id IS NULL THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF v_type NOT IN ('experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other') THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_remarks IS NULL OR btrim(p_remarks) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- The reference number is taken here rather than on the screen, so two certificates
  -- issued at the same moment are numbered one after the other. The lock is held until
  -- the transaction ends.
  IF v_reference IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_staff_certificate_reference'));
    SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
    FROM public.school_staff_certificates
    WHERE reference_no ~ ('^TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-[0-9]+$');
    v_reference := 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-' || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_staff_certificates
    (staff_user_id, certificate_type, purpose, reference_no, issued_on, body, issued_by)
  VALUES
    (p_staff_user_id, v_type, nullif(btrim(coalesce(p_purpose, '')), ''),
     v_reference, v_issued_on, btrim(p_remarks), auth.uid())
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row)
  || jsonb_build_object(
    'staff_name', v_person.full_name,
    'staff_role', v_person.role,
    'staff_username', v_person.username,
    'mobile_number', v_person.mobile_number
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.next_staff_certificate_reference(int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.next_staff_certificate_reference(int) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) TO authenticated;


ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_name text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_code text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_role text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_photo_url text;
ALTER TABLE public.school_staff_certificates
  ALTER COLUMN staff_user_id DROP NOT NULL;
ALTER TABLE public.school_staff_certificates
  DROP CONSTRAINT IF EXISTS school_staff_certificates_staff_user_id_fkey;
ALTER TABLE public.school_staff_certificates
  ADD CONSTRAINT school_staff_certificates_staff_user_id_fkey
  FOREIGN KEY (staff_user_id) REFERENCES public.user_profiles(id) ON DELETE SET NULL;
CREATE OR REPLACE FUNCTION public.admin_issue_staff_certificate(
  p_staff_user_id uuid,
  p_certificate_type text,
  p_purpose text,
  p_reference_no text,
  p_issued_on date,
  p_remarks text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_staff_certificates;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'experience');
  v_person public.user_profiles;
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_reference text := nullif(btrim(coalesce(p_reference_no, '')), '');
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT * INTO v_person FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_person.id IS NULL THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF v_type NOT IN ('experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other') THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_remarks IS NULL OR btrim(p_remarks) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- The reference number is taken here rather than on the screen, so two certificates
  -- issued at the same moment are numbered one after the other. The lock is held until
  -- the transaction ends.
  IF v_reference IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_staff_certificate_reference'));
    SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
    FROM public.school_staff_certificates
    WHERE reference_no ~ ('^TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-[0-9]+$');
    v_reference := 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-' || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_staff_certificates
    (staff_user_id, certificate_type, purpose, reference_no, issued_on, body, issued_by,
     staff_name, staff_code, staff_role, staff_photo_url)
  VALUES
    (p_staff_user_id, v_type, nullif(btrim(coalesce(p_purpose, '')), ''),
     v_reference, v_issued_on, btrim(p_remarks), auth.uid(),
     v_person.full_name, v_person.staff_code, v_person.role, v_person.photo_url)
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row)
  || jsonb_build_object(
    'staff_name', v_person.full_name,
    'staff_role', v_person.role,
    'staff_username', v_person.username,
    'mobile_number', v_person.mobile_number
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) TO authenticated;


DROP POLICY IF EXISTS "Admins and owners can read staff certificates" ON public.school_staff_certificates;
DROP POLICY IF EXISTS "Administrators can read staff certificates" ON public.school_staff_certificates;
CREATE POLICY "Administrators can read staff certificates"
ON public.school_staff_certificates FOR SELECT
TO authenticated
USING (public.can_manage_users());
DROP POLICY IF EXISTS "Administrators can remove staff certificates" ON public.school_staff_certificates;
CREATE POLICY "Administrators can remove staff certificates"
ON public.school_staff_certificates FOR DELETE
TO authenticated
USING (public.can_manage_users());
REVOKE INSERT, UPDATE, TRUNCATE, REFERENCES, TRIGGER ON public.school_staff_certificates FROM authenticated;
GRANT SELECT, DELETE ON public.school_staff_certificates TO authenticated;


ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_split boolean NOT NULL DEFAULT false;
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_a_max numeric(6,2) NOT NULL DEFAULT 50;
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_b_max numeric(6,2) NOT NULL DEFAULT 50;
ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS paper_a_marks numeric(6,2);
ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS paper_b_marks numeric(6,2);
ALTER TABLE public.school_exam_subjects DROP CONSTRAINT IF EXISTS school_exam_subjects_paper_max_check;
ALTER TABLE public.school_exam_subjects
  ADD CONSTRAINT school_exam_subjects_paper_max_check
    CHECK (paper_a_max > 0 AND paper_b_max > 0);
CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
  v_split boolean;
  v_a_max numeric;
  v_b_max numeric;
BEGIN
  SELECT max_marks, paper_split, paper_a_max, paper_b_max
    INTO v_max, v_split, v_a_max, v_b_max
  FROM public.school_exam_subjects
  WHERE id = NEW.subject_id;
  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF NEW.obtained_marks IS NOT NULL AND NEW.obtained_marks > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;
  IF v_split THEN
    IF NEW.paper_a_marks IS NOT NULL AND NEW.paper_a_marks > v_a_max THEN
      RAISE EXCEPTION 'Paper A marks cannot be more than the Paper A total of %', v_a_max;
    END IF;
    IF NEW.paper_b_marks IS NOT NULL AND NEW.paper_b_marks > v_b_max THEN
      RAISE EXCEPTION 'Paper B marks cannot be more than the Paper B total of %', v_b_max;
    END IF;
  END IF;
  IF NEW.obtained_marks IS NULL AND NEW.is_absent IS NOT TRUE THEN
    RAISE EXCEPTION 'Enter the marks or mark the student absent';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_exam_marks_validate() FROM PUBLIC, anon, authenticated;
