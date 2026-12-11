CREATE TABLE IF NOT EXISTS public.school_staff_leave_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  leave_type text NOT NULL DEFAULT 'casual'
    CHECK (leave_type IN ('casual', 'sick', 'annual', 'unpaid', 'maternity', 'other')),
  start_date date NOT NULL,
  end_date date NOT NULL,
  reason text,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
  applied_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_leave_range_check CHECK (end_date >= start_date)
);
CREATE INDEX IF NOT EXISTS school_staff_leave_requests_staff_idx
  ON public.school_staff_leave_requests (staff_user_id);
CREATE INDEX IF NOT EXISTS school_staff_leave_requests_status_idx
  ON public.school_staff_leave_requests (status);
CREATE INDEX IF NOT EXISTS school_staff_leave_requests_start_idx
  ON public.school_staff_leave_requests (start_date DESC);
ALTER TABLE public.school_staff_leave_requests ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_leave_requests TO authenticated;
DROP POLICY IF EXISTS "Admins and owners can read leave requests" ON public.school_staff_leave_requests;
CREATE POLICY "Admins and owners can read leave requests"
ON public.school_staff_leave_requests FOR SELECT
TO authenticated
USING (public.can_manage_users() OR staff_user_id = auth.uid());
CREATE TABLE IF NOT EXISTS public.school_staff_subject_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  section_name text,
  subject_name text NOT NULL,
  weekly_periods integer NOT NULL DEFAULT 0 CHECK (weekly_periods >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_staff_subject_assignments_staff_idx
  ON public.school_staff_subject_assignments (staff_user_id);
CREATE INDEX IF NOT EXISTS school_staff_subject_assignments_class_idx
  ON public.school_staff_subject_assignments (class_name, section_name);
ALTER TABLE public.school_staff_subject_assignments ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_subject_assignments TO authenticated;
DROP POLICY IF EXISTS "Admins and owners can read subject assignments" ON public.school_staff_subject_assignments;
CREATE POLICY "Admins and owners can read subject assignments"
ON public.school_staff_subject_assignments FOR SELECT
TO authenticated
USING (public.can_manage_users() OR staff_user_id = auth.uid());
CREATE TABLE IF NOT EXISTS public.school_staff_certificates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  certificate_type text NOT NULL DEFAULT 'experience'
    CHECK (certificate_type IN ('experience', 'salary', 'employment', 'no_objection', 'character', 'other')),
  purpose text,
  reference_no text,
  issued_on date NOT NULL DEFAULT CURRENT_DATE,
  remarks text,
  issued_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_staff_certificates_staff_idx
  ON public.school_staff_certificates (staff_user_id);
CREATE INDEX IF NOT EXISTS school_staff_certificates_issued_idx
  ON public.school_staff_certificates (issued_on DESC);
ALTER TABLE public.school_staff_certificates ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_certificates TO authenticated;
DROP POLICY IF EXISTS "Admins and owners can read staff certificates" ON public.school_staff_certificates;
CREATE POLICY "Admins and owners can read staff certificates"
ON public.school_staff_certificates FOR SELECT
TO authenticated
USING (public.can_manage_users() OR staff_user_id = auth.uid());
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
  IF v_type NOT IN ('casual', 'sick', 'annual', 'unpaid', 'maternity', 'other') THEN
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
    -- covers dates the administrator did not actually agree to.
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
  v_status text := btrim(coalesce(p_status, ''));
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can approve staff leave';
  END IF;
  IF v_status NOT IN ('pending', 'approved', 'rejected', 'cancelled') THEN
    RAISE EXCEPTION 'Choose a valid leave decision';
  END IF;
  UPDATE public.school_staff_leave_requests
     SET status = v_status,
         decided_by = CASE WHEN v_status = 'pending' THEN NULL ELSE auth.uid() END,
         decided_at = CASE WHEN v_status = 'pending' THEN NULL ELSE now() END,
         decision_note = nullif(btrim(coalesce(p_note, '')), '')
   WHERE id = p_id
  RETURNING * INTO v_row;
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'That leave request could not be found';
  END IF;
  RETURN to_jsonb(v_row);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_leave(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove staff leave';
  END IF;
  DELETE FROM public.school_staff_leave_requests WHERE id = p_id RETURNING id INTO v_deleted;
  IF v_deleted IS NULL THEN
    RAISE EXCEPTION 'That leave request could not be found';
  END IF;
  RETURN jsonb_build_object('id', v_deleted);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_save_staff_subject(
  p_id uuid,
  p_staff_user_id uuid,
  p_class_name text,
  p_section_name text,
  p_subject_name text,
  p_weekly_periods integer
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.school_staff_subject_assignments;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change subject assignments';
  END IF;
  IF p_staff_user_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE id = p_staff_user_id) THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF btrim(coalesce(p_class_name, '')) = '' THEN
    RAISE EXCEPTION 'Choose the class';
  END IF;
  IF btrim(coalesce(p_subject_name, '')) = '' THEN
    RAISE EXCEPTION 'Enter the subject';
  END IF;
  IF p_id IS NULL THEN
    INSERT INTO public.school_staff_subject_assignments
      (staff_user_id, class_name, section_name, subject_name, weekly_periods)
    VALUES
      (p_staff_user_id, btrim(p_class_name), nullif(btrim(coalesce(p_section_name, '')), ''),
       btrim(p_subject_name), greatest(coalesce(p_weekly_periods, 0), 0))
    RETURNING * INTO v_row;
  ELSE
    UPDATE public.school_staff_subject_assignments
       SET staff_user_id = p_staff_user_id,
           class_name = btrim(p_class_name),
           section_name = nullif(btrim(coalesce(p_section_name, '')), ''),
           subject_name = btrim(p_subject_name),
           weekly_periods = greatest(coalesce(p_weekly_periods, 0), 0)
     WHERE id = p_id
    RETURNING * INTO v_row;
    IF v_row.id IS NULL THEN
      RAISE EXCEPTION 'That subject assignment could not be found';
    END IF;
  END IF;
  RETURN to_jsonb(v_row);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_subject(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove subject assignments';
  END IF;
  DELETE FROM public.school_staff_subject_assignments WHERE id = p_id RETURNING id INTO v_deleted;
  IF v_deleted IS NULL THEN
    RAISE EXCEPTION 'That subject assignment could not be found';
  END IF;
  RETURN jsonb_build_object('id', v_deleted);
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_issue_staff_certificate(
  p_staff_user_id uuid,
  p_certificate_type text,
  p_purpose text,
  p_reference_no text,
  p_issued_on date,
  p_remarks text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.school_staff_certificates;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'experience');
  v_person public.user_profiles;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT * INTO v_person FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_person.id IS NULL THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF v_type NOT IN ('experience', 'salary', 'employment', 'no_objection', 'character', 'other') THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  INSERT INTO public.school_staff_certificates
    (staff_user_id, certificate_type, purpose, reference_no, issued_on, remarks, issued_by)
  VALUES
    (p_staff_user_id, v_type, nullif(btrim(coalesce(p_purpose, '')), ''),
     nullif(btrim(coalesce(p_reference_no, '')), ''), coalesce(p_issued_on, CURRENT_DATE),
     nullif(btrim(coalesce(p_remarks, '')), ''), auth.uid())
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row)
    || jsonb_build_object(
         'staff_name', v_person.full_name,
         'staff_role', v_person.role,
         'staff_username', v_person.username,
         'mobile_number', v_person.mobile_number
       );
END;
$$;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_certificate(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove staff certificates';
  END IF;
  DELETE FROM public.school_staff_certificates WHERE id = p_id RETURNING id INTO v_deleted;
  IF v_deleted IS NULL THEN
    RAISE EXCEPTION 'That certificate could not be found';
  END IF;
  RETURN jsonb_build_object('id', v_deleted);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_leave(uuid, uuid, text, date, date, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_set_staff_leave_status(uuid, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_leave(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_subject(uuid, uuid, text, text, text, integer) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_subject(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_certificate(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_leave(uuid, uuid, text, date, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_leave_status(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_leave(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_subject(uuid, uuid, text, text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_subject(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_certificate(uuid) TO authenticated;


ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS cnic text;
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'user_profiles_status_check'
      AND conrelid = 'public.user_profiles'::regclass
  ) THEN
    ALTER TABLE public.user_profiles DROP CONSTRAINT user_profiles_status_check;
  END IF;
  ALTER TABLE public.user_profiles
    ADD CONSTRAINT user_profiles_status_check
    CHECK (status IN ('active', 'suspended', 'inactive', 'left'));
END $$;
GRANT SELECT (cnic) ON public.user_profiles TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_set_account_status(p_user_id uuid, p_status text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  remaining_admins int;
  target_role text;
  target_status text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change account status';
  END IF;
  IF p_status NOT IN ('active', 'suspended', 'inactive', 'left') THEN
    RAISE EXCEPTION 'Account status must be active, suspended, inactive or left';
  END IF;
  SELECT role, status INTO target_role, target_status
  FROM public.user_profiles WHERE id = p_user_id;
  IF target_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF p_status <> 'active' THEN
    IF p_user_id = auth.uid() THEN
      RAISE EXCEPTION 'You cannot suspend your own account';
    END IF;
    IF target_role = 'admin' AND target_status = 'active' THEN
      SELECT count(*) INTO remaining_admins
      FROM public.user_profiles
      WHERE role = 'admin' AND status = 'active' AND id <> p_user_id;
      IF remaining_admins = 0 THEN
        RAISE EXCEPTION 'The last administrator account cannot be suspended';
      END IF;
    END IF;
  END IF;
  UPDATE public.user_profiles SET status = p_status WHERE id = p_user_id;
END $function$;
CREATE OR REPLACE FUNCTION public.admin_set_staff_cnic(p_user_id uuid, p_cnic text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_role text;
  v_cnic text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change staff CNIC';
  END IF;
  SELECT role INTO v_role FROM public.user_profiles WHERE id = p_user_id;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF v_role IN ('parent', 'student') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;
  v_cnic := nullif(regexp_replace(coalesce(p_cnic, ''), '[^0-9]', '', 'g'), '');
  IF v_cnic IS NOT NULL AND length(v_cnic) <> 13 THEN
    RAISE EXCEPTION 'A CNIC must be exactly 13 digits';
  END IF;
  UPDATE public.user_profiles SET cnic = v_cnic WHERE id = p_user_id;
  RETURN jsonb_build_object('user_id', p_user_id, 'cnic', v_cnic);
END $function$;
REVOKE EXECUTE ON FUNCTION public.admin_set_staff_cnic(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_cnic(uuid, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.admin_set_account_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_account_status(uuid, text) TO authenticated;


ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS staff_code text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS full_name_urdu text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS marital_status text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS relation_type text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS father_name text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS gender text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS qualification text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS previous_experience text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS joining_date date;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS home_address text;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS leaving_date date;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS leaving_reason text;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_profiles_marital_status_check') THEN
    ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_marital_status_check
      CHECK (marital_status IS NULL OR marital_status IN ('unmarried', 'married'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_profiles_relation_type_check') THEN
    ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_relation_type_check
      CHECK (relation_type IS NULL OR relation_type IN ('son', 'daughter', 'wife'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'user_profiles_gender_check') THEN
    ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_gender_check
      CHECK (gender IS NULL OR gender IN ('male', 'female'));
  END IF;
END $$;
ALTER TABLE public.user_profiles DROP CONSTRAINT IF EXISTS user_profiles_role_check;
ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_role_check
  CHECK (role IN ('admin', 'teacher', 'parent', 'office_assistant', 'accountant', 'support_staff', 'student'));
CREATE SEQUENCE IF NOT EXISTS public.staff_code_seq;
CREATE UNIQUE INDEX IF NOT EXISTS user_profiles_staff_code_key
  ON public.user_profiles (staff_code)
  WHERE staff_code IS NOT NULL;
DO $$
DECLARE
  r record;
  v_next bigint;
BEGIN
  SELECT COALESCE(
           MAX(NULLIF(regexp_replace(staff_code, '\D', '', 'g'), '')::bigint),
           0
         )
    INTO v_next
  FROM public.user_profiles
  WHERE staff_code IS NOT NULL;
  FOR r IN
    SELECT id
    FROM public.user_profiles
    WHERE staff_code IS NULL
      AND role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff')
    ORDER BY created_at, full_name
  LOOP
    v_next := v_next + 1;
    UPDATE public.user_profiles
       SET staff_code = 'STF-' || lpad(v_next::text, 3, '0')
     WHERE id = r.id;
  END LOOP;
  PERFORM setval('public.staff_code_seq', GREATEST(v_next, 1), v_next > 0);
END $$;
GRANT SELECT (
  staff_code, full_name_urdu, marital_status, relation_type, father_name, gender,
  qualification, previous_experience, joining_date, home_address, leaving_date, leaving_reason
) ON public.user_profiles TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_staff_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  doc_type text NOT NULL CHECK (doc_type IN ('agreement', 'cnic_front', 'cnic_back', 'degree', 'experience', 'other')),
  file_name text NOT NULL,
  file_path text NOT NULL,
  file_url text NOT NULL,
  file_size bigint,
  mime_type text,
  uploaded_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_staff_documents_staff_idx
  ON public.school_staff_documents (staff_user_id, doc_type);
ALTER TABLE public.school_staff_documents ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_documents TO authenticated;
DROP POLICY IF EXISTS "Administrators can read staff documents" ON public.school_staff_documents;
CREATE POLICY "Administrators can read staff documents"
ON public.school_staff_documents FOR SELECT
TO authenticated
USING (public.can_manage_users());
CREATE OR REPLACE FUNCTION public.is_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
SELECT EXISTS (
  SELECT 1 FROM public.user_profiles
  WHERE id = auth.uid()
    AND role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff')
    AND status = 'active'
);
$function$;
CREATE OR REPLACE FUNCTION public.admin_provision_account(
  p_username text,
  p_password text,
  p_full_name text,
  p_role text,
  p_student_id uuid DEFAULT NULL,
  p_mobile text DEFAULT NULL
)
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
  IF p_role NOT IN ('admin', 'teacher', 'parent', 'office_assistant', 'accountant', 'support_staff', 'student') THEN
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
  IF p_role = 'student' THEN
    IF p_student_id IS NULL THEN
      RAISE EXCEPTION 'A student account must be linked to a student record';
    END IF;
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
CREATE OR REPLACE FUNCTION public.admin_save_staff_member(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  v_is_new boolean := nullif(btrim(coalesce(p_payload->>'user_id', '')), '') IS NULL;
  v_user_id uuid := nullif(btrim(coalesce(p_payload->>'user_id', '')), '')::uuid;
  v_username text := lower(btrim(coalesce(p_payload->>'username', '')));
  v_password text := nullif(p_payload->>'password', '');
  v_full_name text := btrim(coalesce(p_payload->>'full_name', ''));
  v_role text := coalesce(nullif(btrim(coalesce(p_payload->>'role', '')), ''), 'teacher');
  v_mobile text := nullif(btrim(coalesce(p_payload->>'mobile_number', '')), '');
  v_status text := coalesce(nullif(btrim(coalesce(p_payload->>'status', '')), ''), 'active');
  v_cnic text := nullif(regexp_replace(coalesce(p_payload->>'cnic', ''), '\D', '', 'g'), '');
  v_existing_role text;
  v_is_self boolean := false;
  v_staff_code text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can manage staff';
  END IF;
  IF v_role NOT IN ('teacher', 'office_assistant', 'accountant', 'admin', 'support_staff') THEN
    RAISE EXCEPTION 'That staff role is not allowed';
  END IF;
  IF v_status NOT IN ('active', 'suspended', 'inactive', 'left') THEN
    RAISE EXCEPTION 'That staff status is not allowed';
  END IF;
  IF v_full_name = '' THEN
    RAISE EXCEPTION 'A full name is required';
  END IF;
  IF v_cnic IS NOT NULL AND length(v_cnic) <> 13 THEN
    RAISE EXCEPTION 'A CNIC must be exactly 13 digits';
  END IF;
  IF v_mobile IS NOT NULL AND length(regexp_replace(v_mobile, '\D', '', 'g')) < 10 THEN
    RAISE EXCEPTION 'A mobile number needs at least 10 digits';
  END IF;
  -- Someone who is not active has to say when they stopped and why, so the record is
  -- never left in an unexplained state.
  IF v_status <> 'active' THEN
    IF nullif(btrim(coalesce(p_payload->>'leaving_date', '')), '') IS NULL THEN
      RAISE EXCEPTION 'A leaving date is required when the staff member is not active';
    END IF;
    IF nullif(btrim(coalesce(p_payload->>'leaving_reason', '')), '') IS NULL THEN
      RAISE EXCEPTION 'A leaving reason is required when the staff member is not active';
    END IF;
  END IF;
  IF v_is_new THEN
    IF v_password IS NULL THEN
      RAISE EXCEPTION 'A password is required for a new staff member';
    END IF;
    IF v_username = '' THEN
      RAISE EXCEPTION 'A username is required';
    END IF;
    -- The account itself is created by the same function the rest of the app uses, so the
    -- rules about usernames, passwords and the pseudo-email are not written out twice.
    v_user_id := public.admin_provision_account(
      p_username => v_username,
      p_password => v_password,
      p_full_name => v_full_name,
      p_role => v_role,
      p_student_id => NULL,
      p_mobile => v_mobile
    );
  ELSE
    SELECT role, (id = auth.uid())
      INTO v_existing_role, v_is_self
      FROM public.user_profiles
     WHERE id = v_user_id;
    IF v_existing_role IS NULL THEN
      RAISE EXCEPTION 'That staff record no longer exists';
    END IF;
    IF v_existing_role IN ('parent', 'student') THEN
      RAISE EXCEPTION 'That account type is not allowed';
    END IF;
    IF v_is_self AND v_role <> v_existing_role THEN
      RAISE EXCEPTION 'You cannot change your own role';
    END IF;
    IF v_is_self AND v_status <> 'active' THEN
      RAISE EXCEPTION 'You cannot change your own account status';
    END IF;
    IF v_existing_role = 'admin' AND v_role <> 'admin'
       AND (SELECT count(*) FROM public.user_profiles WHERE role = 'admin' AND status = 'active') <= 1 THEN
      RAISE EXCEPTION 'The last administrator account cannot be demoted';
    END IF;
    IF v_username <> '' AND v_username <> (SELECT username FROM public.user_profiles WHERE id = v_user_id) THEN
      PERFORM public.admin_reset_username(v_user_id, v_username);
    END IF;
    -- A blank password on an edit leaves the existing one alone; the office sets a new one
    -- only when they mean to. The reset goes through the existing guarded function.
    IF v_password IS NOT NULL THEN
      PERFORM public.admin_set_password(v_user_id, v_password);
    END IF;
  END IF;
  SELECT staff_code INTO v_staff_code FROM public.user_profiles WHERE id = v_user_id;
  IF v_staff_code IS NULL THEN
    v_staff_code := 'STF-' || lpad(nextval('public.staff_code_seq')::text, 3, '0');
  END IF;
  UPDATE public.user_profiles SET
    staff_code = v_staff_code,
    username = CASE WHEN v_username = '' THEN username ELSE v_username END,
    full_name = v_full_name,
    full_name_urdu = nullif(btrim(coalesce(p_payload->>'full_name_urdu', '')), ''),
    role = v_role,
    status = v_status,
    marital_status = nullif(btrim(coalesce(p_payload->>'marital_status', '')), ''),
    relation_type = nullif(btrim(coalesce(p_payload->>'relation_type', '')), ''),
    father_name = nullif(btrim(coalesce(p_payload->>'father_name', '')), ''),
    gender = nullif(btrim(coalesce(p_payload->>'gender', '')), ''),
    date_of_birth = nullif(btrim(coalesce(p_payload->>'date_of_birth', '')), '')::date,
    cnic = v_cnic,
    qualification = nullif(btrim(coalesce(p_payload->>'qualification', '')), ''),
    previous_experience = nullif(btrim(coalesce(p_payload->>'previous_experience', '')), ''),
    joining_date = nullif(btrim(coalesce(p_payload->>'joining_date', '')), '')::date,
    mobile_number = v_mobile,
    home_address = nullif(btrim(coalesce(p_payload->>'home_address', '')), ''),
    photo_url = nullif(btrim(coalesce(p_payload->>'photo_url', '')), ''),
    -- A reactivated staff member does not keep a stale leaving note.
    leaving_date = CASE WHEN v_status = 'active' THEN NULL
                        ELSE nullif(btrim(coalesce(p_payload->>'leaving_date', '')), '')::date END,
    leaving_reason = CASE WHEN v_status = 'active' THEN NULL
                          ELSE nullif(btrim(coalesce(p_payload->>'leaving_reason', '')), '') END
  WHERE id = v_user_id;
  RETURN jsonb_build_object(
    'user_id', v_user_id,
    'staff_code', v_staff_code,
    'username', (SELECT username FROM public.user_profiles WHERE id = v_user_id),
    'full_name', v_full_name,
    'role', v_role,
    'status', v_status,
    'created', v_is_new
  );
END $function$;
CREATE OR REPLACE FUNCTION public.admin_save_staff_document(
  p_staff_user_id uuid,
  p_doc_type text,
  p_file_name text,
  p_file_path text,
  p_file_url text,
  p_file_size bigint DEFAULT NULL,
  p_mime_type text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_role text;
  v_id uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can add staff documents';
  END IF;
  SELECT role INTO v_role FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'That staff record no longer exists';
  END IF;
  IF v_role IN ('parent', 'student') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;
  IF p_doc_type NOT IN ('agreement', 'cnic_front', 'cnic_back', 'degree', 'experience', 'other') THEN
    RAISE EXCEPTION 'That document type is not allowed';
  END IF;
  IF nullif(btrim(coalesce(p_file_name, '')), '') IS NULL
     OR nullif(btrim(coalesce(p_file_path, '')), '') IS NULL
     OR nullif(btrim(coalesce(p_file_url, '')), '') IS NULL THEN
    RAISE EXCEPTION 'The uploaded file is missing its details';
  END IF;
  INSERT INTO public.school_staff_documents (
    staff_user_id, doc_type, file_name, file_path, file_url, file_size, mime_type, uploaded_by
  ) VALUES (
    p_staff_user_id, p_doc_type, btrim(p_file_name), btrim(p_file_path), btrim(p_file_url),
    p_file_size, p_mime_type, auth.uid()
  )
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'doc_type', p_doc_type, 'file_name', btrim(p_file_name));
END $function$;
CREATE OR REPLACE FUNCTION public.admin_delete_staff_document(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_path text;
  v_name text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove staff documents';
  END IF;
  DELETE FROM public.school_staff_documents
   WHERE id = p_id
  RETURNING file_path, file_name INTO v_path, v_name;
  IF v_path IS NULL THEN
    RAISE EXCEPTION 'That document no longer exists';
  END IF;
  RETURN jsonb_build_object('id', p_id, 'file_path', v_path, 'file_name', v_name);
END $function$;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_member(jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_save_staff_document(uuid, text, text, text, text, bigint, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_delete_staff_document(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_member(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_save_staff_document(uuid, text, text, text, text, bigint, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_staff_document(uuid) TO authenticated;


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
    -- Keep a status the school office has already set; only fill in the default.
    status = CASE
      WHEN public.school_staff_attendance.check_in_at IS NULL
        THEN 'present'
      ELSE public.school_staff_attendance.status
    END,
    check_in_at = v_check_in_at,
    check_in_lat = CASE
      WHEN public.school_staff_attendance.check_in_at IS NULL
        THEN v_lat ELSE public.school_staff_attendance.check_in_lat
    END,
    check_in_lng = CASE
      WHEN public.school_staff_attendance.check_in_at IS NULL
        THEN v_lng ELSE public.school_staff_attendance.check_in_lng
    END,
    check_in_distance_m = CASE
      WHEN public.school_staff_attendance.check_in_at IS NULL
        THEN v_distance ELSE public.school_staff_attendance.check_in_distance_m
    END,
    check_in_inside = CASE
      WHEN public.school_staff_attendance.check_in_at IS NULL
        THEN v_inside ELSE public.school_staff_attendance.check_in_inside
    END,
    marked_by = COALESCE(public.school_staff_attendance.marked_by, v_uid),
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