ALTER TABLE public.user_profiles DROP CONSTRAINT IF EXISTS user_profiles_role_check;
ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_role_check
  CHECK (role = ANY (ARRAY[
    'admin', 'teacher', 'parent', 'student', 'student_parent',
    'office_assistant', 'accountant', 'support_staff'
  ]));
CREATE OR REPLACE FUNCTION public.family_signal(raw text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $function$
  SELECT CASE WHEN length(d3) >= 10 THEN d3 ELSE '' END
  FROM (
    SELECT CASE
             WHEN length(d2) = 12 AND left(d2, 2) = '92' THEN substr(d2, 3)
             ELSE d2
           END AS d3
    FROM (
      SELECT regexp_replace(d1, '^0+', '') AS d2
      FROM (
        SELECT CASE
                 WHEN length(d0) >= 12 AND left(d0, 4) = '0092' THEN substr(d0, 5)
                 WHEN length(d0) >= 12 AND left(d0, 2) = '92' THEN substr(d0, 3)
                 ELSE d0
               END AS d1
        FROM (
          SELECT regexp_replace(coalesce(raw, ''), '[^0-9]', '', 'g') AS d0
        ) a
      ) b
    ) c
  ) d;
$function$;
CREATE OR REPLACE FUNCTION public.student_family_signals(p_student public.school_students)
RETURNS text[]
LANGUAGE sql
STABLE
SET search_path = public
AS $function$
  SELECT ARRAY(
    SELECT DISTINCT signal
    FROM (
      VALUES
        (public.family_signal(p_student.fathers_cnic)),
        (public.family_signal(p_student.guardian_cnic)),
        (public.family_signal(p_student.guardian_phone)),
        (public.family_signal(p_student.father_contact_number)),
        (public.family_signal(p_student.messaging_number)),
        (public.family_signal(p_student.whatsapp_number))
    ) AS signals(signal)
    WHERE signal <> ''
  );
$function$;
CREATE OR REPLACE FUNCTION public.link_family_siblings(p_student_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_signals text[];
  v_family uuid[];
  v_links integer := 0;
BEGIN
  IF p_student_id IS NULL THEN
    RETURN 0;
  END IF;
  SELECT public.student_family_signals(s)
    INTO v_signals
  FROM public.school_students s
  WHERE s.id = p_student_id;
  IF v_signals IS NULL OR array_length(v_signals, 1) IS NULL THEN
    RETURN 0;
  END IF;
  SELECT array_agg(DISTINCT s.id)
    INTO v_family
  FROM public.school_students s
  WHERE s.status = 'active'
    AND public.student_family_signals(s) && v_signals;
  IF v_family IS NULL OR array_length(v_family, 1) IS NULL THEN
    RETURN 0;
  END IF;
  WITH family AS (
    SELECT unnest(v_family) AS student_id
  ),
  accounts AS (
    -- A guardian's login: already attached to a brother or sister of this child.
    SELECT l.parent_user_id AS user_id
    FROM public.parent_student_links l
    WHERE l.student_id = ANY (v_family)
    UNION
    -- A child's own login.
    SELECT p.id AS user_id
    FROM public.user_profiles p
    WHERE p.student_id = ANY (v_family)
      AND p.role IN ('student', 'student_parent')
      AND p.status = 'active'
  ),
  inserted AS (
    INSERT INTO public.parent_student_links (parent_user_id, student_id)
    SELECT a.user_id, f.student_id
    FROM accounts a
    CROSS JOIN family f
    ON CONFLICT (parent_user_id, student_id) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO v_links FROM inserted;
  RETURN v_links;
END $function$;
CREATE OR REPLACE FUNCTION public.link_all_family_siblings()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_row record;
  v_total integer := 0;
BEGIN
  FOR v_row IN SELECT id FROM public.school_students WHERE status = 'active' LOOP
    v_total := v_total + public.link_family_siblings(v_row.id);
  END LOOP;
  RETURN v_total;
END $function$;
CREATE OR REPLACE FUNCTION public.ensure_my_family_links()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_ids uuid[];
  v_id uuid;
  v_total integer := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN 0;
  END IF;
  SELECT array_agg(DISTINCT attached.student_id)
    INTO v_ids
  FROM (
    SELECT p.student_id AS student_id
    FROM public.user_profiles p
    WHERE p.id = auth.uid()
      AND p.student_id IS NOT NULL
    UNION
    SELECT l.student_id
    FROM public.parent_student_links l
    WHERE l.parent_user_id = auth.uid()
  ) attached;
  IF v_ids IS NULL OR array_length(v_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;
  FOREACH v_id IN ARRAY v_ids LOOP
    v_total := v_total + public.link_family_siblings(v_id);
  END LOOP;
  RETURN v_total;
END $function$;
CREATE OR REPLACE FUNCTION public.school_students_link_family()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  PERFORM public.link_family_siblings(NEW.id);
  RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS school_students_family_links ON public.school_students;
CREATE TRIGGER school_students_family_links
AFTER INSERT OR UPDATE ON public.school_students
FOR EACH ROW EXECUTE FUNCTION public.school_students_link_family();
CREATE OR REPLACE FUNCTION public.user_profiles_link_family()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF NEW.student_id IS NOT NULL AND NEW.role IN ('student', 'student_parent') THEN
    PERFORM public.link_family_siblings(NEW.student_id);
  END IF;
  RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS user_profiles_family_links ON public.user_profiles;
CREATE TRIGGER user_profiles_family_links
AFTER INSERT OR UPDATE ON public.user_profiles
FOR EACH ROW EXECUTE FUNCTION public.user_profiles_link_family();
CREATE OR REPLACE FUNCTION public.own_student_id()
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT student_id FROM public.user_profiles
  WHERE id = auth.uid()
    AND role IN ('student', 'student_parent')
    AND status = 'active'
    AND student_id IS NOT NULL
$function$;
CREATE OR REPLACE FUNCTION public.admin_provision_account(p_username text, p_password text, p_full_name text, p_role text, p_student_id uuid DEFAULT NULL::uuid, p_mobile text DEFAULT NULL::text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  new_id uuid := gen_random_uuid();
  clean_username text := lower(btrim(p_username));
  pseudo_email text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;
  IF p_role NOT IN ('admin', 'teacher', 'parent', 'office_assistant', 'accountant', 'support_staff', 'student', 'student_parent') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;
  IF length(clean_username) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;
  IF p_password IS NULL OR length(p_password) < 6 THEN
    RAISE EXCEPTION 'Password must be at least 6 characters';
  END IF;
  IF p_full_name IS NULL OR btrim(p_full_name) = '' THEN
    RAISE EXCEPTION 'A full name is required';
  END IF;
  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE lower(username) = clean_username) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;
  IF p_role IN ('student', 'student_parent') AND p_student_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
      RAISE EXCEPTION 'That student record no longer exists';
    END IF;
    IF EXISTS (SELECT 1 FROM public.user_profiles WHERE student_id = p_student_id) THEN
      RAISE EXCEPTION 'This student already has a portal login';
    END IF;
  END IF;
  pseudo_email := clean_username || '@schooldesk.local';
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = pseudo_email) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;
  INSERT INTO auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data, is_super_admin,
    confirmation_token, recovery_token,
    email_change, email_change_token_new, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token,
    email_change_confirm_status, is_sso_user, is_anonymous
  ) VALUES (
    '00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated',
    pseudo_email, extensions.crypt(p_password, extensions.gen_salt('bf')),
    now(), now(), now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'role', p_role),
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    false,
    '', '', '', '', '', '', '', '',
    0, false, false
  );
  INSERT INTO auth.identities (
    id, user_id, identity_data, provider, provider_id,
    last_sign_in_at, created_at, updated_at
  ) VALUES (
    new_id, new_id,
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    'email', new_id::text, now(), now(), now()
  );
  INSERT INTO public.user_profiles (id, username, full_name, role, status, student_id, mobile_number)
  VALUES (new_id, clean_username, btrim(p_full_name), p_role, 'active', p_student_id, nullif(btrim(coalesce(p_mobile, '')), ''));
  RETURN new_id;
END $function$;
CREATE OR REPLACE FUNCTION public.admin_ensure_parent_login(p_username text, p_password text, p_full_name text, p_student_id uuid, p_mobile text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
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
    IF v_existing_role NOT IN ('parent', 'student_parent') THEN
      RAISE EXCEPTION 'Username already taken';
    END IF;
    v_user_id := v_existing_id;
  ELSE
    v_user_id := public.admin_provision_account(
      v_clean, p_password, p_full_name, 'student_parent', NULL, p_mobile
    );
    v_created := true;
  END IF;
  INSERT INTO public.parent_student_links (parent_user_id, student_id)
  VALUES (v_user_id, p_student_id)
  ON CONFLICT (parent_user_id, student_id) DO NOTHING;
  -- The whole family is linked, not only the child just admitted.
  PERFORM public.link_family_siblings(p_student_id);
  RETURN jsonb_build_object('created', v_created, 'user_id', v_user_id, 'username', v_clean);
END $function$;
REVOKE EXECUTE ON FUNCTION public.family_signal(text) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.student_family_signals(public.school_students) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.link_family_siblings(uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.school_students_link_family() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.user_profiles_link_family() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.link_all_family_siblings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_all_family_siblings() TO authenticated;
REVOKE EXECUTE ON FUNCTION public.ensure_my_family_links() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_my_family_links() TO authenticated;
GRANT EXECUTE ON FUNCTION public.own_student_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) TO authenticated;
DO $catchup$
DECLARE
  v_links integer;
BEGIN
  v_links := public.link_all_family_siblings();
  RAISE NOTICE 'Family auto-link catch-up created % new links', v_links;
END
$catchup$;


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


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'received_by_name'
  ) THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN received_by_name text;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'received_by_role'
  ) THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN received_by_role text;
  END IF;
END $$;
UPDATE public.school_fee_payments p
SET received_by_name = coalesce(nullif(btrim(u.full_name), ''), nullif(btrim(u.username), ''), 'Staff'),
    received_by_role = u.role
FROM public.user_profiles u
WHERE u.id = p.recorded_by
  AND p.received_by_name IS NULL;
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
SET search_path = 'public'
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
  v_applied numeric(10,2);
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
  v_received_by_name text;
  v_received_by_role text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  -- Who is taking this money, and what they are in the school. Read here rather than passed
  -- in by the browser so a receipt cannot be made to name someone who did not collect it.
  SELECT coalesce(nullif(btrim(p.full_name), ''), nullif(btrim(p.username), ''), 'Staff'),
         p.role
    INTO v_received_by_name, v_received_by_role
  FROM public.user_profiles p
  WHERE p.id = auth.uid();
  v_received_by_name := coalesce(v_received_by_name, 'Staff');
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
  v_due := greatest(coalesce(p_due_fee, v_balance), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);
  v_new_balance := greatest(0, v_balance - v_amount);
  -- What this receipt actually took off the account. When the student owed less than the
  -- amount handed over, the balance stops at zero and only the owed part is applied.
  v_applied := v_balance - v_new_balance;
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee, applied_amount,
    received_by_name, received_by_role
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable, v_applied,
    v_received_by_name, v_received_by_role
  )
  RETURNING id INTO v_payment_id;
  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_student.id, 'payment', v_amount, v_new_balance);
  UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_student.id;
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
    'applied_amount', v_applied,
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status,
    'received_by_name', v_received_by_name,
    'received_by_role', v_received_by_role
  );
END $function$;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_fee_transactions'
      AND column_name = 'received_by_name'
  ) THEN
    ALTER TABLE public.school_fee_transactions ADD COLUMN received_by_name text;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_fee_transactions'
      AND column_name = 'received_by_role'
  ) THEN
    ALTER TABLE public.school_fee_transactions ADD COLUMN received_by_role text;
  END IF;
END $$;
UPDATE public.school_fee_transactions t
SET received_by_name = p.received_by_name,
    received_by_role = p.received_by_role
FROM public.school_fee_payments p
WHERE p.student_id = t.student_id
  AND p.created_at = t.created_at
  AND t.kind = 'payment'
  AND t.received_by_name IS NULL
  AND p.received_by_name IS NOT NULL;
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
SET search_path = 'public'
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
  v_applied numeric(10,2);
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
  v_received_by_name text;
  v_received_by_role text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  -- Who is taking this money, and what they are in the school. Read here rather than passed
  -- in by the browser so a receipt cannot be made to name someone who did not collect it.
  SELECT coalesce(nullif(btrim(p.full_name), ''), nullif(btrim(p.username), ''), 'Staff'),
         p.role
    INTO v_received_by_name, v_received_by_role
  FROM public.user_profiles p
  WHERE p.id = auth.uid();
  v_received_by_name := coalesce(v_received_by_name, 'Staff');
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
  v_due := greatest(coalesce(p_due_fee, v_balance), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);
  v_new_balance := greatest(0, v_balance - v_amount);
  -- What this receipt actually took off the account. When the student owed less than the
  -- amount handed over, the balance stops at zero and only the owed part is applied.
  v_applied := v_balance - v_new_balance;
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee, applied_amount,
    received_by_name, received_by_role
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable, v_applied,
    v_received_by_name, v_received_by_role
  )
  RETURNING id INTO v_payment_id;
  -- The ledger line carries the same collector as the receipt, so the student's own fee
  -- history reads like the printed slip.
  INSERT INTO public.school_fee_transactions (
    student_id, kind, amount, balance_after, received_by_name, received_by_role
  ) VALUES (
    v_student.id, 'payment', v_amount, v_new_balance, v_received_by_name, v_received_by_role
  );
  UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_student.id;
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
    'applied_amount', v_applied,
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status,
    'received_by_name', v_received_by_name,
    'received_by_role', v_received_by_role
  );
END $function$;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(
  uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric
) TO authenticated;


CREATE OR REPLACE FUNCTION public.portal_my_students()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_ids uuid[];
  v_payload jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;
  SELECT array_agg(DISTINCT linked.student_id)
  INTO v_ids
  FROM (
    SELECT l.student_id FROM parent_student_links l WHERE l.parent_user_id = auth.uid()
    UNION
    SELECT own_student_id() AS student_id
  ) linked
  WHERE linked.student_id IS NOT NULL;
  IF v_ids IS NULL OR array_length(v_ids, 1) IS NULL THEN
    RETURN jsonb_build_object('students', '[]'::jsonb);
  END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'full_name'), '[]'::jsonb)
  INTO v_payload
  FROM (
    SELECT jsonb_build_object(
      'id', s.id,
      'full_name', s.full_name,
      'fathers_name', s.fathers_name,
      'class_name', s.class_name,
      'section_name', s.section_name,
      'roll_number', s.roll_number,
      'guardian_phone', s.guardian_phone,
      'guardian_name', s.guardian_name,
      'photo_url', s.photo_url,
      'status', s.status,
      'fee_balance', coalesce(s.fee_balance, 0),
      'concession_approval_status', s.concession_approval_status,
      'concession_approved_by', s.concession_approved_by,
      'concession_approved_at', s.concession_approved_at,
      'fee_concession_category', s.fee_concession_category
    ) AS entry
    FROM school_students s
    WHERE s.id = ANY (v_ids)
  ) rows;
  RETURN jsonb_build_object('students', v_payload);
END;
$$;
CREATE OR REPLACE FUNCTION public.portal_fee_payments(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_allowed boolean;
  v_payload jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM parent_student_links l
    WHERE l.parent_user_id = auth.uid() AND l.student_id = p_student_id
  ) OR own_student_id() = p_student_id
  INTO v_allowed;
  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_linked');
  END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'payment_date' DESC), '[]'::jsonb)
  INTO v_payload
  FROM (
    SELECT jsonb_build_object(
      'id', p.id,
      'receipt_number', p.receipt_number,
      'amount', p.amount,
      'method', p.method,
      'payment_date', p.payment_date,
      'remarks', p.remarks,
      'balance_after', p.balance_after,
      'voided', coalesce(p.voided, false),
      'challan_number', p.challan_number,
      'received_by_name', p.received_by_name,
      'received_by_role', p.received_by_role
    ) AS entry
    FROM school_fee_payments p
    WHERE p.student_id = p_student_id
    ORDER BY p.payment_date DESC, p.created_at DESC
    LIMIT 100
  ) rows;
  RETURN jsonb_build_object('payments', v_payload);
END;
$$;
CREATE OR REPLACE FUNCTION public.portal_exams(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_allowed boolean;
  v_class text;
  v_due numeric;
  v_exams jsonb;
  v_datesheet jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM parent_student_links l
    WHERE l.parent_user_id = auth.uid() AND l.student_id = p_student_id
  ) OR own_student_id() = p_student_id
  INTO v_allowed;
  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_linked');
  END IF;
  SELECT s.class_name, greatest(coalesce(s.fee_balance, 0), 0)
  INTO v_class, v_due
  FROM school_students s
  WHERE s.id = p_student_id;
  -- The exam cycles the school has switched on, newest first.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'period_start' DESC NULLS LAST), '[]'::jsonb)
  INTO v_exams
  FROM (
    SELECT jsonb_build_object(
      'id', e.id,
      'name', e.name,
      'period_start', e.period_start,
      'period_end', e.period_end
    ) AS entry
    FROM school_exam_types e
    WHERE coalesce(e.is_active, true)
  ) cycles;
  -- The date sheet for this student's class only.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'exam_date', entry ->> 'start_time'), '[]'::jsonb)
  INTO v_datesheet
  FROM (
    SELECT jsonb_build_object(
      'id', d.id,
      'exam_type_id', d.exam_type_id,
      'class_name', d.class_name,
      'exam_date', d.exam_date,
      'weekday', d.weekday,
      'subject_name', d.subject_name,
      'start_time', d.start_time,
      'end_time', d.end_time,
      'room_number', d.room_number
    ) AS entry
    FROM school_exam_datesheet d
    WHERE d.class_name = v_class
  ) sheet;
  IF v_due > 0 THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'due_amount', v_due,
      'exams', v_exams,
      'datesheet', v_datesheet,
      'results', '[]'::jsonb
    );
  END IF;
  RETURN jsonb_build_object(
    'blocked', false,
    'due_amount', 0,
    'exams', v_exams,
    'datesheet', v_datesheet,
    'results', (
      SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'subject_name'), '[]'::jsonb)
      FROM (
        SELECT jsonb_build_object(
          'id', m.id,
          'exam_type_id', m.exam_type_id,
          'subject_name', sub.subject_name,
          'max_marks', sub.max_marks,
          'pass_marks', sub.pass_marks,
          'obtained_marks', m.obtained_marks,
          'paper_a_marks', m.paper_a_marks,
          'paper_b_marks', m.paper_b_marks,
          'is_absent', coalesce(m.is_absent, false),
          'grade', m.grade
        ) AS entry
        FROM school_exam_marks m
        LEFT JOIN school_exam_subjects sub ON sub.id = m.subject_id
        WHERE m.student_id = p_student_id
      ) marks
    )
  );
END;
$$;
CREATE OR REPLACE FUNCTION public.portal_utility(p_class_name text, p_section_name text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_timetable jsonb;
  v_events jsonb;
  v_holidays jsonb;
  v_announcements jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY (entry ->> 'day_of_week')::int, (entry ->> 'period')::int), '[]'::jsonb)
  INTO v_timetable
  FROM (
    SELECT jsonb_build_object(
      'id', t.id,
      'class_name', t.class_name,
      'section_name', t.section_name,
      'day_of_week', t.day_of_week,
      'period', t.period,
      'subject', t.subject,
      'teacher_name', t.teacher_name,
      'start_time', t.start_time,
      'end_time', t.end_time,
      'room', t.room
    ) AS entry
    FROM school_timetables t
    WHERE t.class_name = p_class_name
      AND (p_section_name IS NULL OR p_section_name = '' OR t.section_name = p_section_name)
  ) tt;
  -- Events from a month back onwards, so the portal shows what is coming up and
  -- what has just happened without carrying years of history.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'event_date'), '[]'::jsonb)
  INTO v_events
  FROM (
    SELECT jsonb_build_object(
      'id', e.id,
      'title', e.title,
      'event_date', e.event_date,
      'end_date', e.end_date,
      'location', e.location,
      'description', e.description,
      'event_type', e.event_type,
      'status', e.status
    ) AS entry
    FROM school_events e
    WHERE coalesce(e.status, 'upcoming') <> 'cancelled'
      AND coalesce(e.end_date, e.event_date) >= (current_date - interval '31 days')
  ) ev;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'day_date' DESC), '[]'::jsonb)
  INTO v_holidays
  FROM (
    SELECT jsonb_build_object(
      'id', c.id,
      'day_date', c.day_date,
      'end_date', c.end_date,
      'day_type', c.day_type,
      'title', c.title,
      'notes', c.notes
    ) AS entry
    FROM school_calendar_days c
    WHERE coalesce(c.day_type, 'holiday') <> 'working'
  ) hol;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'start_date' DESC NULLS LAST), '[]'::jsonb)
  INTO v_announcements
  FROM (
    SELECT jsonb_build_object(
      'id', a.id,
      'title', a.title,
      'body', a.body,
      'audience', a.audience,
      'priority', a.priority,
      'start_date', a.start_date,
      'end_date', a.end_date
    ) AS entry
    FROM school_announcements a
    WHERE coalesce(a.is_active, true)
      AND (a.end_date IS NULL OR a.end_date >= current_date)
    ORDER BY a.start_date DESC NULLS LAST
    LIMIT 30
  ) ann;
  RETURN jsonb_build_object(
    'timetable', v_timetable,
    'events', v_events,
    'holidays', v_holidays,
    'announcements', v_announcements
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.portal_my_students() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_fee_payments(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_exams(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_utility(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_my_students() TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_fee_payments(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_exams(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_utility(text, text) TO authenticated;


DROP POLICY IF EXISTS "staff_select_half_day_leaves" ON public.school_half_day_leaves;
DROP POLICY IF EXISTS "half_day_leaves_select_staff" ON public.school_half_day_leaves;
DROP POLICY IF EXISTS "half_day_leaves_select_family" ON public.school_half_day_leaves;
CREATE POLICY "half_day_leaves_select_staff"
ON public.school_half_day_leaves FOR SELECT
TO authenticated
USING (is_staff());
CREATE POLICY "half_day_leaves_select_family"
ON public.school_half_day_leaves FOR SELECT
TO authenticated
USING (
  student_id = own_student_id()
  OR EXISTS (
    SELECT 1 FROM parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_half_day_leaves.student_id
  )
);
