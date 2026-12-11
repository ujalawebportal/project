CREATE TABLE IF NOT EXISTS school_half_day_leaves (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL,
  leave_date date NOT NULL DEFAULT CURRENT_DATE,
  exit_time timestamptz NOT NULL DEFAULT now(),
  request_mode text NOT NULL CHECK (request_mode IN ('In-Person', 'Phone Call')),
  receiver_name text NOT NULL,
  receiver_cnic text NOT NULL,
  reason text NOT NULL,
  approved_by text NOT NULL,
  gate_pass_id text UNIQUE NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_half_day_leaves_student_idx ON school_half_day_leaves (student_id);
CREATE INDEX IF NOT EXISTS school_half_day_leaves_date_idx ON school_half_day_leaves (leave_date);
ALTER TABLE school_half_day_leaves ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT ON school_half_day_leaves TO authenticated;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.sequences WHERE sequence_name = 'school_half_day_leaves_seq') THEN
    CREATE SEQUENCE school_half_day_leaves_seq START 1;
  END IF;
END $$;
GRANT USAGE ON SEQUENCE school_half_day_leaves_seq TO authenticated;
DROP POLICY IF EXISTS "staff_select_half_day_leaves" ON school_half_day_leaves;
CREATE POLICY "staff_select_half_day_leaves"
ON school_half_day_leaves FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "staff_insert_half_day_leaves" ON school_half_day_leaves;
CREATE POLICY "staff_insert_half_day_leaves"
ON school_half_day_leaves FOR INSERT
TO authenticated
WITH CHECK (true);
DROP FUNCTION IF EXISTS create_half_day_leave(uuid, text, text, text, text, text);
CREATE OR REPLACE FUNCTION create_half_day_leave(
  p_student_id uuid,
  p_request_mode text,
  p_receiver_name text,
  p_receiver_cnic text,
  p_reason text,
  p_approved_by text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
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
BEGIN
  -- Validate request_mode
  IF p_request_mode NOT IN ('In-Person', 'Phone Call') THEN
    RAISE EXCEPTION 'Invalid request_mode: must be In-Person or Phone Call';
  END IF;
  -- Validate required fields
  IF COALESTRIM(p_receiver_name) = '' OR COALESCTIM(p_receiver_cnic) = '' OR COALESCTIM(p_reason) = '' OR COALESCTIM(p_approved_by) = '' THEN
    RAISE EXCEPTION 'All fields (receiver_name, receiver_cnic, reason, approved_by) are required';
  END IF;
  -- Generate gate_pass_id
  v_gate_pass_id := 'GP-' || lpad(nextval('school_half_day_leaves_seq')::text, 4, '0');
  -- Fetch student info for notification
  SELECT full_name, class_name, section_name
  INTO v_student_name, v_class_name, v_section_name
  FROM school_students
  WHERE id = p_student_id;
  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  -- Insert the half-day leave record
  INSERT INTO school_half_day_leaves (student_id, leave_date, exit_time, request_mode, receiver_name, receiver_cnic, reason, approved_by, gate_pass_id)
  VALUES (p_student_id, v_today, now(), p_request_mode, p_receiver_name, p_receiver_cnic, p_reason, p_approved_by, v_gate_pass_id)
  RETURNING id INTO v_leave_id;
  -- Update today's attendance to 'half_day' (upsert preserves existing record)
  INSERT INTO school_attendance (student_id, attendance_date, status, note)
  VALUES (p_student_id, v_today, 'half_day', 'Half-day gate pass issued')
  ON CONFLICT (student_id, attendance_date)
  DO UPDATE SET status = 'half_day', note = 'Half-day gate pass issued';
  -- Build notification message
  v_day_name := to_char(v_today, 'Day');
  v_day_name := btrim(v_day_name);
  v_date_text := to_char(v_today, 'DD Month YYYY');
  v_time_text := to_char(now(), 'HH12:MI AM');
  v_notification_body := 'Half-Day Alert: ' || v_student_name || ' (Class ' || COALESCTIM(v_class_name, '') ||
    ') has been released from school on ' || v_day_name || ', ' || v_date_text || ' at exactly ' || v_time_text ||
    '. Handed over to: ' || p_receiver_name || ' (CNIC: ' || p_receiver_cnic || ').';
  -- Insert portal notification (dedup by student_id + notification_type + attendance_date)
  INSERT INTO school_portal_notifications (student_id, notification_type, title, body, attendance_date, created_by)
  VALUES (p_student_id, 'half_day_alert', 'Half-Day Gate Pass', v_notification_body, v_today, auth.uid())
  ON CONFLICT (student_id, notification_type, attendance_date)
  DO UPDATE SET title = 'Half-Day Gate Pass', body = v_notification_body;
  -- Return the full leave record as JSON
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
    'created_at', h.created_at
  )
  INTO v_leave_record
  FROM school_half_day_leaves h
  WHERE h.id = v_leave_id;
  RETURN v_leave_record;
END;
$$;
REVOKE EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text) TO authenticated;


DROP FUNCTION IF EXISTS create_half_day_leave(uuid, text, text, text, text, text);
CREATE OR REPLACE FUNCTION create_half_day_leave(
  p_student_id uuid,
  p_request_mode text,
  p_receiver_name text,
  p_receiver_cnic text,
  p_reason text,
  p_approved_by text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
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
  v_gate_pass_id := 'GP-' || lpad(nextval('school_half_day_leaves_seq')::text, 4, '0');
  SELECT full_name, class_name, section_name
  INTO v_student_name, v_class_name, v_section_name
  FROM school_students
  WHERE id = p_student_id;
  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  INSERT INTO school_half_day_leaves (student_id, leave_date, exit_time, request_mode, receiver_name, receiver_cnic, reason, approved_by, gate_pass_id)
  VALUES (p_student_id, v_today, now(), p_request_mode, p_receiver_name, p_receiver_cnic, p_reason, p_approved_by, v_gate_pass_id)
  RETURNING id INTO v_leave_id;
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
    'created_at', h.created_at
  )
  INTO v_leave_record
  FROM school_half_day_leaves h
  WHERE h.id = v_leave_id;
  RETURN v_leave_record;
END;
$$;
REVOKE EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text) TO authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_half_day_leaves' AND column_name = 'receiver_photo_url'
  ) THEN
    ALTER TABLE school_half_day_leaves ADD COLUMN receiver_photo_url text;
  END IF;
END $$;
DROP FUNCTION IF EXISTS create_half_day_leave(uuid, text, text, text, text, text);
CREATE OR REPLACE FUNCTION create_half_day_leave(
  p_student_id uuid,
  p_request_mode text,
  p_receiver_name text,
  p_receiver_cnic text,
  p_reason text,
  p_approved_by text,
  p_receiver_photo_url text DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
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
  v_gate_pass_id := 'GP-' || lpad(nextval('school_half_day_leaves_seq')::text, 4, '0');
  SELECT full_name, class_name, section_name
  INTO v_student_name, v_class_name, v_section_name
  FROM school_students
  WHERE id = p_student_id;
  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  INSERT INTO school_half_day_leaves (student_id, leave_date, exit_time, request_mode, receiver_name, receiver_cnic, reason, approved_by, gate_pass_id, receiver_photo_url)
  VALUES (p_student_id, v_today, now(), p_request_mode, p_receiver_name, p_receiver_cnic, p_reason, p_approved_by, v_gate_pass_id, p_receiver_photo_url)
  RETURNING id INTO v_leave_id;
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
    'created_at', h.created_at
  )
  INTO v_leave_record
  FROM school_half_day_leaves h
  WHERE h.id = v_leave_id;
  RETURN v_leave_record;
END;
$$;
REVOKE EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION create_half_day_leave(uuid, text, text, text, text, text, text) TO authenticated;


ALTER TABLE school_attendance
  DROP CONSTRAINT IF EXISTS school_attendance_status_check;
ALTER TABLE school_attendance
  ADD CONSTRAINT school_attendance_status_check
  CHECK (status = ANY (ARRAY['present'::text, 'absent'::text, 'late'::text, 'leave'::text, 'half_day'::text]));


ALTER TABLE school_half_day_leaves
  DROP CONSTRAINT IF EXISTS school_half_day_leaves_student_id_fkey;
ALTER TABLE school_half_day_leaves
  ADD CONSTRAINT school_half_day_leaves_student_id_fkey
  FOREIGN KEY (student_id) REFERENCES school_students(id) ON DELETE CASCADE;
NOTIFY pgrst, 'reload schema';


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'blood_group'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN blood_group text;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic text;
  END IF;
END $$;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic_file'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic_file text;
  END IF;
END $$;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'tc_slc_number'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN tc_slc_number text;
  END IF;
END $$;


CREATE OR REPLACE FUNCTION public.create_admission_notification(
  p_student_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_class text;
  v_title text := 'Admission confirmed';
  v_body text;
  v_id uuid;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student record no longer exists';
  END IF;
  v_class := coalesce(
    nullif(btrim(coalesce(v_student.admitted_in_class, '')), ''),
    nullif(btrim(coalesce(v_student.class_name, '')), ''),
    'their new class'
  );
  v_class := regexp_replace(v_class, '^class\s+', '', 'i');
  v_body := format(
    'Congratulations! Your child %s has been admitted to Class %s at The Ujala School.',
    v_student.full_name,
    v_class
  );
  SELECT id INTO v_id
  FROM public.school_portal_notifications
  WHERE student_id = p_student_id
    AND notification_type = 'admission'
  ORDER BY created_at DESC
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    UPDATE public.school_portal_notifications
    SET title = v_title,
        body = v_body,
        created_by = auth.uid(),
        created_at = now()
    WHERE id = v_id;
    RETURN v_id;
  END IF;
  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, created_by
  )
  VALUES (
    p_student_id, 'admission', v_title, v_body, NULL, auth.uid()
  )
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.create_admission_notification(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_admission_notification(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_ensure_parent_login(
  p_username text,
  p_password text,
  p_full_name text,
  p_student_id uuid,
  p_mobile text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
DECLARE
  v_clean text := lower(btrim(coalesce(p_username, '')));
  v_existing_id uuid;
  v_existing_role text;
  v_user_id uuid;
  v_created boolean := false;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;
  IF length(v_clean) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;
  IF p_student_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'That student record no longer exists';
  END IF;
  SELECT id, role INTO v_existing_id, v_existing_role
  FROM public.user_profiles
  WHERE lower(username) = v_clean
  LIMIT 1;
  IF v_existing_id IS NOT NULL THEN
    IF v_existing_role <> 'parent' THEN
      RAISE EXCEPTION 'Username already taken';
    END IF;
    v_user_id := v_existing_id;
  ELSE
    v_user_id := public.admin_provision_account(
      v_clean, p_password, p_full_name, 'parent', NULL, p_mobile
    );
    v_created := true;
  END IF;
  INSERT INTO public.parent_student_links (parent_user_id, student_id)
  VALUES (v_user_id, p_student_id)
  ON CONFLICT (parent_user_id, student_id) DO NOTHING;
  RETURN jsonb_build_object('created', v_created, 'user_id', v_user_id, 'username', v_clean);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) TO authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles' AND column_name = 'date_of_birth'
  ) THEN
    ALTER TABLE public.user_profiles ADD COLUMN date_of_birth date;
  END IF;
END $$;
GRANT SELECT (date_of_birth) ON public.user_profiles TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_birthday_wishes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  person_type text NOT NULL CHECK (person_type IN ('student', 'staff')),
  person_id uuid NOT NULL,
  person_name text NOT NULL,
  wish_date date NOT NULL,
  message text NOT NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_birthday_wishes_person_day_key UNIQUE (person_type, person_id, wish_date)
);
ALTER TABLE public.school_birthday_wishes ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_birthday_wishes TO authenticated;
DROP POLICY IF EXISTS "Staff can read birthday wishes" ON public.school_birthday_wishes;
CREATE POLICY "Staff can read birthday wishes"
ON public.school_birthday_wishes FOR SELECT
TO authenticated
USING (public.is_staff());
CREATE OR REPLACE FUNCTION public.birthday_list_for(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_me public.user_profiles%ROWTYPE;
  v_is_teacher boolean := false;
  v_classes text[];
  v_rows jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_me FROM public.user_profiles WHERE id = auth.uid();
  v_is_teacher := (v_me.role = 'teacher');
  IF v_is_teacher AND btrim(coalesce(v_me.full_name, '')) <> '' THEN
    SELECT array_agg(DISTINCT btrim(class_name)) INTO v_classes
    FROM public.school_sections
    WHERE lower(btrim(coalesce(class_teacher, ''))) = lower(btrim(v_me.full_name))
      AND btrim(coalesce(class_teacher, '')) <> ''
      AND btrim(coalesce(class_name, '')) <> '';
  END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry->>'sortName'), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT jsonb_build_object(
             'kind', 'student',
             'id', s.id,
             'name', s.full_name,
             'label', trim(both ' ' from concat_ws(' · ', nullif(btrim(coalesce(s.class_name, '')), ''), nullif(btrim(coalesce(s.section_name, '')), ''))),
             'phone', coalesce(
               nullif(btrim(coalesce(s.whatsapp_number, '')), ''),
               nullif(btrim(coalesce(s.messaging_number, '')), ''),
               nullif(btrim(coalesce(s.father_contact_number, '')), ''),
               nullif(btrim(coalesce(s.guardian_phone, '')), ''),
               nullif(btrim(coalesce(s.mother_number, '')), '')
             ),
             'sortName', s.full_name
           ) AS entry
    FROM public.school_students s
    WHERE s.status = 'active'
      AND s.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM s.date_of_birth) = EXTRACT(MONTH FROM p_date)
      AND EXTRACT(DAY FROM s.date_of_birth) = EXTRACT(DAY FROM p_date)
      AND (
        NOT v_is_teacher
        OR v_classes IS NULL
        OR cardinality(v_classes) = 0
        OR btrim(coalesce(s.class_name, '')) = ANY (v_classes)
      )
    UNION ALL
    SELECT jsonb_build_object(
             'kind', 'staff',
             'id', u.id,
             'name', u.full_name,
             'label', CASE u.role
                        WHEN 'admin' THEN 'Administrator'
                        WHEN 'teacher' THEN 'Teacher'
                        WHEN 'accountant' THEN 'Accountant'
                        WHEN 'office_assistant' THEN 'Office Assistant'
                        ELSE initcap(replace(u.role, '_', ' '))
                      END,
             'phone', nullif(btrim(coalesce(u.mobile_number, '')), ''),
             'sortName', u.full_name
           ) AS entry
    FROM public.user_profiles u
    WHERE u.status = 'active'
      AND u.role IN ('admin', 'teacher', 'accountant', 'office_assistant')
      AND u.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM u.date_of_birth) = EXTRACT(MONTH FROM p_date)
      AND EXTRACT(DAY FROM u.date_of_birth) = EXTRACT(DAY FROM p_date)
  ) listed;
  RETURN v_rows;
END $$;
REVOKE EXECUTE ON FUNCTION public.birthday_list_for(date) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.run_daily_birthday_check(p_date date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_day date := coalesce(p_date, current_date);
  v_person record;
  v_message text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  FOR v_person IN
    SELECT DISTINCT s.id, s.full_name
    FROM public.school_students s
    WHERE s.status = 'active'
      AND s.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM s.date_of_birth) = EXTRACT(MONTH FROM v_day)
      AND EXTRACT(DAY FROM s.date_of_birth) = EXTRACT(DAY FROM v_day)
  LOOP
    v_message := format('Happy Birthday %s! Warmest birthday wishes from The Ujala School family.', v_person.full_name);
    INSERT INTO public.school_birthday_wishes (person_type, person_id, person_name, wish_date, message, created_by)
    VALUES ('student', v_person.id, v_person.full_name, v_day, v_message, auth.uid())
    ON CONFLICT (person_type, person_id, wish_date) DO NOTHING;
    INSERT INTO public.school_portal_notifications (student_id, notification_type, title, body, attendance_date, created_by)
    VALUES (v_person.id, 'birthday', 'Happy Birthday!', v_message, v_day, auth.uid())
    ON CONFLICT (student_id, notification_type, attendance_date) DO NOTHING;
  END LOOP;
  FOR v_person IN
    SELECT u.id, u.full_name
    FROM public.user_profiles u
    WHERE u.status = 'active'
      AND u.role IN ('admin', 'teacher', 'accountant', 'office_assistant')
      AND u.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM u.date_of_birth) = EXTRACT(MONTH FROM v_day)
      AND EXTRACT(DAY FROM u.date_of_birth) = EXTRACT(DAY FROM v_day)
  LOOP
    v_message := format('Happy Birthday %s! Warmest birthday wishes from The Ujala School family.', v_person.full_name);
    INSERT INTO public.school_birthday_wishes (person_type, person_id, person_name, wish_date, message, created_by)
    VALUES ('staff', v_person.id, v_person.full_name, v_day, v_message, auth.uid())
    ON CONFLICT (person_type, person_id, wish_date) DO NOTHING;
  END LOOP;
  RETURN public.birthday_list_for(v_day);
END $$;
REVOKE EXECUTE ON FUNCTION public.run_daily_birthday_check(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.run_daily_birthday_check(date) TO authenticated;
CREATE OR REPLACE FUNCTION public.fetch_todays_birthdays(p_date date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN public.birthday_list_for(coalesce(p_date, current_date));
END $$;
REVOKE EXECUTE ON FUNCTION public.fetch_todays_birthdays(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_todays_birthdays(date) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_set_staff_birthday(
  p_user_id uuid,
  p_date_of_birth date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_role text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change staff birthdays';
  END IF;
  SELECT role INTO v_role FROM public.user_profiles WHERE id = p_user_id;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF v_role IN ('parent', 'student') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;
  UPDATE public.user_profiles
  SET date_of_birth = p_date_of_birth
  WHERE id = p_user_id;
  RETURN jsonb_build_object('user_id', p_user_id, 'date_of_birth', p_date_of_birth);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_set_staff_birthday(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_birthday(uuid, date) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_staff_pay_packages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  basic_salary numeric(12,2) NOT NULL DEFAULT 0,
  house_rent_allowance numeric(12,2) NOT NULL DEFAULT 0,
  conveyance_allowance numeric(12,2) NOT NULL DEFAULT 0,
  medical_allowance numeric(12,2) NOT NULL DEFAULT 0,
  other_allowance numeric(12,2) NOT NULL DEFAULT 0,
  pf_percentage numeric(5,2) NOT NULL DEFAULT 0,
  absent_deduction_rate numeric(12,2) NOT NULL DEFAULT 0,
  late_deduction_rate numeric(12,2) NOT NULL DEFAULT 0,
  effective_from date,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_pay_packages_staff_key UNIQUE (staff_user_id)
);
CREATE TABLE IF NOT EXISTS public.school_staff_advances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  advance_date date NOT NULL DEFAULT current_date,
  amount numeric(12,2) NOT NULL,
  monthly_installment numeric(12,2) NOT NULL DEFAULT 0,
  purpose text,
  status text NOT NULL DEFAULT 'active',
  closed_on date,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_advances_status_check CHECK (status IN ('active', 'closed'))
);
CREATE TABLE IF NOT EXISTS public.school_staff_salary_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  period_month date NOT NULL,
  staff_name text NOT NULL DEFAULT '',
  staff_role text NOT NULL DEFAULT '',
  basic_salary numeric(12,2) NOT NULL DEFAULT 0,
  house_rent_allowance numeric(12,2) NOT NULL DEFAULT 0,
  conveyance_allowance numeric(12,2) NOT NULL DEFAULT 0,
  medical_allowance numeric(12,2) NOT NULL DEFAULT 0,
  other_allowance numeric(12,2) NOT NULL DEFAULT 0,
  gross_salary numeric(12,2) NOT NULL DEFAULT 0,
  absent_days integer NOT NULL DEFAULT 0,
  late_days integer NOT NULL DEFAULT 0,
  absent_deduction numeric(12,2) NOT NULL DEFAULT 0,
  late_deduction numeric(12,2) NOT NULL DEFAULT 0,
  advance_deduction numeric(12,2) NOT NULL DEFAULT 0,
  pf_deduction numeric(12,2) NOT NULL DEFAULT 0,
  other_deduction numeric(12,2) NOT NULL DEFAULT 0,
  total_deductions numeric(12,2) NOT NULL DEFAULT 0,
  net_salary numeric(12,2) NOT NULL DEFAULT 0,
  advance_id uuid REFERENCES public.school_staff_advances(id) ON DELETE SET NULL,
  payment_method text NOT NULL DEFAULT 'cash',
  paid_on date NOT NULL DEFAULT current_date,
  note text,
  paid_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_salary_payments_period_key UNIQUE (staff_user_id, period_month)
);
CREATE TABLE IF NOT EXISTS public.school_staff_pf_contributions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  period_month date NOT NULL,
  basic_salary numeric(12,2) NOT NULL DEFAULT 0,
  employee_contribution numeric(12,2) NOT NULL DEFAULT 0,
  school_contribution numeric(12,2) NOT NULL DEFAULT 0,
  payment_id uuid REFERENCES public.school_staff_salary_payments(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_pf_contributions_period_key UNIQUE (staff_user_id, period_month)
);
CREATE INDEX IF NOT EXISTS school_staff_salary_payments_staff_idx
  ON public.school_staff_salary_payments (staff_user_id, period_month DESC);
CREATE INDEX IF NOT EXISTS school_staff_advances_staff_idx
  ON public.school_staff_advances (staff_user_id, status);
ALTER TABLE public.school_staff_pay_packages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_staff_advances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_staff_salary_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_staff_pf_contributions ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_pay_packages TO authenticated;
GRANT SELECT ON public.school_staff_advances TO authenticated;
GRANT SELECT ON public.school_staff_salary_payments TO authenticated;
GRANT SELECT ON public.school_staff_pf_contributions TO authenticated;
DROP POLICY IF EXISTS "Administrators can read pay packages" ON public.school_staff_pay_packages;
CREATE POLICY "Administrators can read pay packages"
ON public.school_staff_pay_packages FOR SELECT
TO authenticated
USING (public.can_manage_users());
DROP POLICY IF EXISTS "Administrators can read staff advances" ON public.school_staff_advances;
CREATE POLICY "Administrators can read staff advances"
ON public.school_staff_advances FOR SELECT
TO authenticated
USING (public.can_manage_users());
DROP POLICY IF EXISTS "Administrators can read salary payments" ON public.school_staff_salary_payments;
CREATE POLICY "Administrators can read salary payments"
ON public.school_staff_salary_payments FOR SELECT
TO authenticated
USING (public.can_manage_users());
DROP POLICY IF EXISTS "Administrators can read pf contributions" ON public.school_staff_pf_contributions;
CREATE POLICY "Administrators can read pf contributions"
ON public.school_staff_pf_contributions FOR SELECT
TO authenticated
USING (public.can_manage_users());
CREATE OR REPLACE FUNCTION public.admin_save_staff_pay_package(
  p_staff_user_id uuid,
  p_basic_salary numeric,
  p_house_rent_allowance numeric,
  p_conveyance_allowance numeric,
  p_medical_allowance numeric,
  p_other_allowance numeric,
  p_pf_percentage numeric,
  p_absent_deduction_rate numeric,
  p_late_deduction_rate numeric,
  p_effective_from date DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change pay packages';
  END IF;
  IF p_staff_user_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = p_staff_user_id AND role IN ('admin', 'teacher', 'accountant', 'office_assistant')
  ) THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF coalesce(p_basic_salary, 0) < 0
     OR coalesce(p_house_rent_allowance, 0) < 0
     OR coalesce(p_conveyance_allowance, 0) < 0
     OR coalesce(p_medical_allowance, 0) < 0
     OR coalesce(p_other_allowance, 0) < 0
     OR coalesce(p_pf_percentage, 0) < 0
     OR coalesce(p_absent_deduction_rate, 0) < 0
     OR coalesce(p_late_deduction_rate, 0) < 0 THEN
    RAISE EXCEPTION 'Amounts cannot be negative';
  END IF;
  INSERT INTO public.school_staff_pay_packages (
    staff_user_id, basic_salary, house_rent_allowance, conveyance_allowance,
    medical_allowance, other_allowance, pf_percentage, absent_deduction_rate,
    late_deduction_rate, effective_from, notes
  )
  VALUES (
    p_staff_user_id, coalesce(p_basic_salary, 0), coalesce(p_house_rent_allowance, 0),
    coalesce(p_conveyance_allowance, 0), coalesce(p_medical_allowance, 0),
    coalesce(p_other_allowance, 0), coalesce(p_pf_percentage, 0),
    coalesce(p_absent_deduction_rate, 0), coalesce(p_late_deduction_rate, 0),
    p_effective_from, nullif(btrim(coalesce(p_notes, '')), '')
  )
  ON CONFLICT (staff_user_id) DO UPDATE SET
    basic_salary = excluded.basic_salary,
    house_rent_allowance = excluded.house_rent_allowance,
    conveyance_allowance = excluded.conveyance_allowance,
    medical_allowance = excluded.medical_allowance,
    other_allowance = excluded.other_allowance,
    pf_percentage = excluded.pf_percentage,
    absent_deduction_rate = excluded.absent_deduction_rate,
    late_deduction_rate = excluded.late_deduction_rate,
    effective_from = excluded.effective_from,
    notes = excluded.notes,
    updated_at = now()
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'staff_user_id', p_staff_user_id);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_pay_package(uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_pay_package(uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_save_staff_advance(
  p_staff_user_id uuid,
  p_advance_date date,
  p_amount numeric,
  p_monthly_installment numeric,
  p_purpose text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can record salary advances';
  END IF;
  IF p_staff_user_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = p_staff_user_id AND role IN ('admin', 'teacher', 'accountant', 'office_assistant')
  ) THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF coalesce(p_amount, 0) <= 0 THEN
    RAISE EXCEPTION 'Enter the advance amount';
  END IF;
  IF coalesce(p_monthly_installment, 0) < 0 THEN
    RAISE EXCEPTION 'The monthly instalment cannot be negative';
  END IF;
  INSERT INTO public.school_staff_advances (
    staff_user_id, advance_date, amount, monthly_installment, purpose, created_by
  )
  VALUES (
    p_staff_user_id,
    coalesce(p_advance_date, current_date),
    p_amount,
    coalesce(p_monthly_installment, 0),
    nullif(btrim(coalesce(p_purpose, '')), ''),
    auth.uid()
  )
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'staff_user_id', p_staff_user_id, 'amount', p_amount);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_advance(uuid, date, numeric, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_advance(uuid, date, numeric, numeric, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_close_staff_advance(p_advance_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can settle salary advances';
  END IF;
  UPDATE public.school_staff_advances
  SET status = 'closed', closed_on = current_date
  WHERE id = p_advance_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That advance could not be found';
  END IF;
  RETURN jsonb_build_object('id', p_advance_id, 'status', 'closed');
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_close_staff_advance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_close_staff_advance(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_advance(p_advance_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_recovered numeric;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove salary advances';
  END IF;
  SELECT coalesce(sum(advance_deduction), 0) INTO v_recovered
  FROM public.school_staff_salary_payments
  WHERE advance_id = p_advance_id;
  IF v_recovered > 0 THEN
    RAISE EXCEPTION 'This advance already has salary deductions against it. Mark it settled instead.';
  END IF;
  DELETE FROM public.school_staff_advances WHERE id = p_advance_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That advance could not be found';
  END IF;
  RETURN jsonb_build_object('id', p_advance_id, 'deleted', true);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_advance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_advance(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_salary_payment(p_payment_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_staff uuid;
  v_month date;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can undo a salary payment';
  END IF;
  SELECT staff_user_id, period_month INTO v_staff, v_month
  FROM public.school_staff_salary_payments
  WHERE id = p_payment_id;
  IF v_staff IS NULL THEN
    RAISE EXCEPTION 'That salary payment could not be found';
  END IF;
  DELETE FROM public.school_staff_pf_contributions WHERE payment_id = p_payment_id;
  DELETE FROM public.school_staff_salary_payments WHERE id = p_payment_id;
  UPDATE public.school_staff_advances
  SET status = 'active', closed_on = NULL
  WHERE staff_user_id = v_staff AND status = 'closed'
    AND coalesce(amount, 0) > (
      SELECT coalesce(sum(advance_deduction), 0)
      FROM public.school_staff_salary_payments
      WHERE advance_id = public.school_staff_advances.id
    );
  RETURN jsonb_build_object('id', p_payment_id, 'period_month', v_month);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_salary_payment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_salary_payment(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_advance_outstanding(p_staff_user_id uuid)
RETURNS numeric
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT coalesce(sum(
    a.amount - coalesce((
      SELECT sum(p.advance_deduction)
      FROM public.school_staff_salary_payments p
      WHERE p.advance_id = a.id
    ), 0)
  ), 0)
  FROM public.school_staff_advances a
  WHERE a.staff_user_id = p_staff_user_id
    AND a.status = 'active'
    AND public.can_manage_users();
$$;
REVOKE EXECUTE ON FUNCTION public.staff_advance_outstanding(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_advance_outstanding(uuid) TO authenticated;
DROP FUNCTION IF EXISTS public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text);
CREATE OR REPLACE FUNCTION public.admin_pay_staff_salary(
  p_staff_user_id uuid,
  p_period_month date,
  p_absent_days integer DEFAULT NULL,
  p_late_days integer DEFAULT NULL,
  p_advance_deduction numeric DEFAULT NULL,
  p_other_deduction numeric DEFAULT 0,
  p_payment_method text DEFAULT 'cash',
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_package public.school_staff_pay_packages%ROWTYPE;
  v_staff public.user_profiles%ROWTYPE;
  v_month date;
  v_absent integer;
  v_late integer;
  v_allowances numeric;
  v_gross numeric;
  v_absent_deduction numeric;
  v_late_deduction numeric;
  v_pf numeric;
  v_advance numeric := 0;
  v_other numeric;
  v_total numeric;
  v_net numeric;
  v_advance_row public.school_staff_advances%ROWTYPE;
  v_outstanding numeric;
  v_advance_id uuid;
  v_payment_id uuid;
  v_paid_on date := current_date;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can pay salaries';
  END IF;
  v_month := date_trunc('month', coalesce(p_period_month, current_date))::date;
  SELECT * INTO v_staff FROM public.user_profiles WHERE id = p_staff_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  SELECT * INTO v_package FROM public.school_staff_pay_packages WHERE staff_user_id = p_staff_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Set up a pay package for this staff member first';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.school_staff_salary_payments
    WHERE staff_user_id = p_staff_user_id AND period_month = v_month
  ) THEN
    RAISE EXCEPTION 'Salary for this month has already been paid';
  END IF;
  IF p_absent_days IS NULL THEN
    SELECT count(*) INTO v_absent
    FROM public.school_staff_attendance
    WHERE staff_user_id = p_staff_user_id
      AND status = 'absent'
      AND attendance_date >= v_month
      AND attendance_date < (v_month + interval '1 month');
  ELSE
    v_absent := greatest(coalesce(p_absent_days, 0), 0);
  END IF;
  IF p_late_days IS NULL THEN
    SELECT count(*) INTO v_late
    FROM public.school_staff_attendance
    WHERE staff_user_id = p_staff_user_id
      AND status = 'late'
      AND attendance_date >= v_month
      AND attendance_date < (v_month + interval '1 month');
  ELSE
    v_late := greatest(coalesce(p_late_days, 0), 0);
  END IF;
  v_allowances := v_package.house_rent_allowance + v_package.conveyance_allowance
                + v_package.medical_allowance + v_package.other_allowance;
  v_gross := v_package.basic_salary + v_allowances;
  v_absent_deduction := round(v_absent * v_package.absent_deduction_rate, 2);
  v_late_deduction := round(v_late * v_package.late_deduction_rate, 2);
  v_pf := round(v_package.basic_salary * v_package.pf_percentage / 100, 2);
  IF coalesce(p_advance_deduction, 0) > 0 THEN
    SELECT * INTO v_advance_row
    FROM public.school_staff_advances
    WHERE staff_user_id = p_staff_user_id AND status = 'active'
    ORDER BY advance_date, created_at
    LIMIT 1;
    IF FOUND THEN
      SELECT v_advance_row.amount - coalesce((
        SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
        WHERE p.advance_id = v_advance_row.id
      ), 0) INTO v_outstanding;
      v_advance := least(greatest(coalesce(p_advance_deduction, 0), 0), greatest(v_outstanding, 0));
      IF v_advance > 0 THEN
        v_advance_id := v_advance_row.id;
      ELSE
        v_advance := 0;
      END IF;
    END IF;
  END IF;
  v_other := greatest(coalesce(p_other_deduction, 0), 0);
  v_total := v_absent_deduction + v_late_deduction + v_advance + v_pf + v_other;
  v_net := greatest(v_gross - v_total, 0);
  INSERT INTO public.school_staff_salary_payments (
    staff_user_id, period_month, staff_name, staff_role, basic_salary,
    house_rent_allowance, conveyance_allowance, medical_allowance, other_allowance,
    gross_salary, absent_days, late_days, absent_deduction, late_deduction,
    advance_deduction, pf_deduction, other_deduction, total_deductions, net_salary,
    advance_id, payment_method, paid_on, note, paid_by
  )
  VALUES (
    p_staff_user_id, v_month, v_staff.full_name, v_staff.role, v_package.basic_salary,
    v_package.house_rent_allowance, v_package.conveyance_allowance,
    v_package.medical_allowance, v_package.other_allowance,
    v_gross, v_absent, v_late, v_absent_deduction, v_late_deduction,
    v_advance, v_pf, v_other, v_total, v_net,
    v_advance_id, coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
    v_paid_on, nullif(btrim(coalesce(p_note, '')), ''), auth.uid()
  )
  RETURNING id INTO v_payment_id;
  IF v_pf > 0 THEN
    INSERT INTO public.school_staff_pf_contributions (
      staff_user_id, period_month, basic_salary, employee_contribution,
      school_contribution, payment_id
    )
    VALUES (p_staff_user_id, v_month, v_package.basic_salary, v_pf, v_pf, v_payment_id)
    ON CONFLICT (staff_user_id, period_month) DO NOTHING;
  END IF;
  IF v_advance_id IS NOT NULL THEN
    SELECT v_advance_row.amount - coalesce((
      SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
      WHERE p.advance_id = v_advance_id
    ), 0) INTO v_outstanding;
    IF v_outstanding <= 0 THEN
      UPDATE public.school_staff_advances
      SET status = 'closed', closed_on = v_paid_on
      WHERE id = v_advance_id;
    END IF;
  END IF;
  RETURN jsonb_build_object(
    'id', v_payment_id,
    'staff_user_id', p_staff_user_id,
    'staff_name', v_staff.full_name,
    'staff_role', v_staff.role,
    'period_month', v_month,
    'basic_salary', v_package.basic_salary,
    'house_rent_allowance', v_package.house_rent_allowance,
    'conveyance_allowance', v_package.conveyance_allowance,
    'medical_allowance', v_package.medical_allowance,
    'other_allowance', v_package.other_allowance,
    'gross_salary', v_gross,
    'absent_days', v_absent,
    'late_days', v_late,
    'absent_deduction', v_absent_deduction,
    'late_deduction', v_late_deduction,
    'advance_deduction', v_advance,
    'pf_deduction', v_pf,
    'other_deduction', v_other,
    'total_deductions', v_total,
    'net_salary', v_net,
    'payment_method', coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
    'paid_on', v_paid_on
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) TO authenticated;


REVOKE EXECUTE ON FUNCTION public.staff_advance_outstanding(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.staff_advance_outstanding(uuid) TO service_role;