CREATE OR REPLACE FUNCTION public.void_fee_payment(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_payment public.school_fee_payments%ROWTYPE;
  v_reason text;
  v_balance numeric(10,2);
  v_restore numeric(10,2);
  v_new_balance numeric(10,2);
  v_paid numeric(10,2);
  v_status text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  IF v_reason IS NULL THEN
    RAISE EXCEPTION 'A reason is required to reverse a payment';
  END IF;
  IF length(v_reason) > 500 THEN
    RAISE EXCEPTION 'That reason is too long';
  END IF;
  SELECT * INTO v_payment FROM public.school_fee_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That payment no longer exists';
  END IF;
  IF v_payment.voided THEN
    RAISE EXCEPTION 'That payment has already been reversed';
  END IF;
  UPDATE public.school_fee_payments
  SET voided = true, voided_at = now(), voided_by = auth.uid(), void_reason = v_reason
  WHERE id = v_payment.id;
  SELECT coalesce(fee_balance, 0) INTO v_balance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;
  -- Only undo the balance this receipt actually removed. A receipt recorded against
  -- an already-cleared or overpaid account removed nothing, so reversing it restores
  -- nothing; otherwise the balance would climb above what the student owes.
  v_restore := least(coalesce(v_payment.amount, 0), greatest(coalesce(v_balance, 0), 0));
  v_new_balance := coalesce(v_balance, 0) + v_restore;
  IF v_restore > 0 THEN
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_payment.student_id, 'reversal', v_restore, v_new_balance);
    UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_payment.student_id;
  END IF;
  IF v_payment.challan_id IS NOT NULL THEN
    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM public.school_fee_payments
    WHERE challan_id = v_payment.challan_id AND voided = false;
    v_status := CASE
      WHEN v_paid >= coalesce((SELECT total FROM public.school_fee_challans WHERE id = v_payment.challan_id), 0) THEN 'paid'
      WHEN v_paid > 0 THEN 'partial'
      ELSE 'unpaid'
    END;
    UPDATE public.school_fee_challans SET status = v_status WHERE id = v_payment.challan_id;
  END IF;
  RETURN jsonb_build_object(
    'payment_id', v_payment.id,
    'amount', v_payment.amount,
    'restored', v_restore,
    'not_restored', greatest(coalesce(v_payment.amount, 0) - v_restore, 0),
    'balance_after', v_new_balance,
    'reason', v_reason
  );
END $function$;
REVOKE EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) TO authenticated;


CREATE TABLE IF NOT EXISTS school_academic_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_name text NOT NULL UNIQUE,
  start_date date,
  end_date date,
  is_current boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_academic_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_academic_sessions FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_academic_sessions FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_academic_sessions TO authenticated;
DROP POLICY IF EXISTS "setup_sessions_select_staff" ON school_academic_sessions;
CREATE POLICY "setup_sessions_select_staff" ON school_academic_sessions FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_sessions_insert_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_insert_admin" ON school_academic_sessions FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_sessions_update_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_update_admin" ON school_academic_sessions FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_sessions_delete_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_delete_admin" ON school_academic_sessions FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_institution_profile (
  id text PRIMARY KEY DEFAULT 'default',
  school_name text NOT NULL DEFAULT '',
  school_name_urdu text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  website text NOT NULL DEFAULT '',
  affiliation_no text NOT NULL DEFAULT '',
  registration_no text NOT NULL DEFAULT '',
  logo_url text NOT NULL DEFAULT '',
  principal_name text NOT NULL DEFAULT '',
  established_year text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_institution_profile ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_institution_profile FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_institution_profile FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON school_institution_profile TO authenticated;
DROP POLICY IF EXISTS "setup_profile_select_staff" ON school_institution_profile;
CREATE POLICY "setup_profile_select_staff" ON school_institution_profile FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_profile_insert_admin" ON school_institution_profile;
CREATE POLICY "setup_profile_insert_admin" ON school_institution_profile FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_profile_update_admin" ON school_institution_profile;
CREATE POLICY "setup_profile_update_admin" ON school_institution_profile FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
INSERT INTO school_institution_profile (id, school_name, school_name_urdu)
VALUES ('default', 'Ujala Public School', 'اجالا پبلک اسکول')
ON CONFLICT (id) DO NOTHING;
CREATE TABLE IF NOT EXISTS school_system_settings (
  id text PRIMARY KEY,
  category text NOT NULL DEFAULT 'General',
  value text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_system_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_system_settings FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_system_settings FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_system_settings TO authenticated;
DROP POLICY IF EXISTS "setup_settings_select_staff" ON school_system_settings;
CREATE POLICY "setup_settings_select_staff" ON school_system_settings FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_settings_insert_admin" ON school_system_settings;
CREATE POLICY "setup_settings_insert_admin" ON school_system_settings FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_settings_update_admin" ON school_system_settings;
CREATE POLICY "setup_settings_update_admin" ON school_system_settings FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_settings_delete_admin" ON school_system_settings;
CREATE POLICY "setup_settings_delete_admin" ON school_system_settings FOR DELETE
TO authenticated USING (is_admin());
INSERT INTO school_system_settings (id, category, value)
SELECT seed.id, seed.category, seed.value
FROM (VALUES
  ('default_session', 'Academic', '2026-2027'),
  ('school_opening_time', 'Timings', '08:00'),
  ('school_closing_time', 'Timings', '14:00'),
  ('default_fee_due_days', 'Fees', '10'),
  ('absentee_reminder_language', 'Communication', 'English')
) AS seed(id, category, value)
ON CONFLICT (id) DO NOTHING;
CREATE TABLE IF NOT EXISTS school_grading_scales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  grade text NOT NULL,
  min_percent numeric NOT NULL DEFAULT 0 CHECK (min_percent >= 0 AND min_percent <= 100),
  max_percent numeric NOT NULL DEFAULT 100 CHECK (max_percent >= 0 AND max_percent <= 100),
  gpa numeric NOT NULL DEFAULT 0,
  remarks text NOT NULL DEFAULT '',
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (min_percent <= max_percent)
);
ALTER TABLE school_grading_scales ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_grading_scales FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_grading_scales FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_grading_scales TO authenticated;
DROP POLICY IF EXISTS "setup_grading_select_staff" ON school_grading_scales;
CREATE POLICY "setup_grading_select_staff" ON school_grading_scales FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_grading_insert_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_insert_admin" ON school_grading_scales FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_grading_update_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_update_admin" ON school_grading_scales FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_grading_delete_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_delete_admin" ON school_grading_scales FOR DELETE
TO authenticated USING (is_admin());
INSERT INTO school_grading_scales (grade, min_percent, max_percent, gpa, remarks, sort_order)
SELECT seed.grade, seed.min_percent, seed.max_percent, seed.gpa, seed.remarks, seed.sort_order
FROM (VALUES
  ('A+', 80, 100, 4.00, 'Outstanding', 1),
  ('A', 70, 79.99, 3.50, 'Excellent', 2),
  ('B', 60, 69.99, 3.00, 'Very good', 3),
  ('C', 50, 59.99, 2.50, 'Good', 4),
  ('D', 40, 49.99, 2.00, 'Satisfactory', 5),
  ('F', 0, 39.99, 0.00, 'Needs improvement', 6)
) AS seed(grade, min_percent, max_percent, gpa, remarks, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM school_grading_scales);


ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS photo_url text;
GRANT UPDATE (photo_url) ON public.user_profiles TO authenticated;


DO $$
DECLARE
  r record;
  v_pseudo_email text;
BEGIN
  FOR r IN
    SELECT u.id,
           u.email,
           u.raw_app_meta_data,
           (SELECT i.id FROM auth.identities i
             WHERE i.user_id = u.id AND i.provider = 'email'
             ORDER BY i.created_at LIMIT 1) AS identity_id,
           (SELECT i.provider_id FROM auth.identities i
             WHERE i.user_id = u.id AND i.provider = 'email'
             ORDER BY i.created_at LIMIT 1) AS provider_id,
           (SELECT p.role FROM public.user_profiles p WHERE p.id = u.id) AS profile_role
      FROM auth.users u
     WHERE lower(coalesce(u.email, '')) LIKE '%@schooldesk.local'
  LOOP
    v_pseudo_email := lower(r.email);
    UPDATE auth.users
       SET confirmation_token = coalesce(confirmation_token, ''),
           recovery_token = coalesce(recovery_token, ''),
           email_change = coalesce(email_change, ''),
           email_change_token_new = coalesce(email_change_token_new, ''),
           email_change_token_current = coalesce(email_change_token_current, ''),
           phone_change = coalesce(phone_change, ''),
           phone_change_token = coalesce(phone_change_token, ''),
           reauthentication_token = coalesce(reauthentication_token, ''),
           email_change_confirm_status = coalesce(email_change_confirm_status, 0),
           is_sso_user = coalesce(is_sso_user, false),
           is_anonymous = coalesce(is_anonymous, false),
           email_confirmed_at = coalesce(email_confirmed_at, created_at),
           raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb)
             || jsonb_build_object('sub', r.id::text, 'email', v_pseudo_email, 'email_verified', true),
           raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
             || jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'))
             || CASE WHEN r.profile_role IS NOT NULL
                     THEN jsonb_build_object('role', r.profile_role)
                     ELSE '{}'::jsonb END
     WHERE id = r.id;
    IF r.identity_id IS NOT NULL THEN
      UPDATE auth.identities
         SET provider_id = CASE
               WHEN coalesce(provider_id, '') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                 THEN provider_id
               ELSE r.id::text
             END,
             identity_data = coalesce(identity_data, '{}'::jsonb)
               || jsonb_build_object('sub', r.id::text, 'email', v_pseudo_email, 'email_verified', true),
             updated_at = now()
       WHERE id = r.identity_id;
    END IF;
  END LOOP;
END $$;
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
AS $$
DECLARE
  new_id uuid := gen_random_uuid();
  clean_username text := lower(btrim(p_username));
  pseudo_email text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;
  IF p_role NOT IN ('admin', 'teacher', 'parent', 'office_assistant', 'accountant', 'student') THEN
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
END $$;
CREATE OR REPLACE FUNCTION public.admin_reset_username(
  p_user_id uuid,
  p_username text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
DECLARE
  clean_username text := lower(btrim(p_username));
  pseudo_email text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change usernames';
  END IF;
  IF length(clean_username) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE lower(username) = clean_username AND id <> p_user_id
  ) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;
  pseudo_email := clean_username || '@schooldesk.local';
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = pseudo_email AND id <> p_user_id) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;
  UPDATE public.user_profiles
     SET username = clean_username
   WHERE id = p_user_id;
  UPDATE auth.users
     SET email = pseudo_email,
         raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb)
           || jsonb_build_object('email', pseudo_email),
         updated_at = now()
   WHERE id = p_user_id;
  UPDATE auth.identities
     SET identity_data = coalesce(identity_data, '{}'::jsonb)
           || jsonb_build_object('email', pseudo_email),
         updated_at = now()
   WHERE user_id = p_user_id AND provider = 'email';
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_reset_username(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_reset_username(uuid, text) TO authenticated;


DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'due_fee') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN due_fee numeric(10,2);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'fine_amount') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN fine_amount numeric(10,2) NOT NULL DEFAULT 0;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'concession') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN concession numeric(10,2) NOT NULL DEFAULT 0;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'discount') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN discount numeric(10,2) NOT NULL DEFAULT 0;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'payable_fee') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN payable_fee numeric(10,2);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'updated_at') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN updated_at timestamptz;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'updated_by') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN updated_by uuid;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'edit_count') THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN edit_count integer NOT NULL DEFAULT 0;
  END IF;
END $$;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_fee_payments_adjustments_check') THEN
    ALTER TABLE public.school_fee_payments
      ADD CONSTRAINT school_fee_payments_adjustments_check
      CHECK (fine_amount >= 0 AND concession >= 0 AND discount >= 0);
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS school_fee_payments_month_idx
  ON public.school_fee_payments (payment_date DESC, receipt_number);
CREATE OR REPLACE FUNCTION public.set_payment_voucher(
  p_payment_id uuid,
  p_amount numeric,
  p_method text,
  p_payment_date date,
  p_remarks text,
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
  v_payment public.school_fee_payments%ROWTYPE;
  v_method text;
  v_date date;
  v_amount numeric(10,2);
  v_fine numeric(10,2);
  v_concession numeric(10,2);
  v_discount numeric(10,2);
  v_due numeric(10,2);
  v_payable numeric(10,2);
  v_balance numeric(10,2);
  v_delta numeric(10,2);
  v_new_balance numeric(10,2);
  v_challan_total numeric(10,2);
  v_paid numeric(10,2);
  v_status text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  SELECT * INTO v_payment FROM public.school_fee_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That receipt no longer exists';
  END IF;
  IF v_payment.voided THEN
    RAISE EXCEPTION 'That receipt has been reversed, so it cannot be corrected';
  END IF;
  v_amount := p_amount;
  IF v_amount IS NULL OR v_amount <= 0 THEN
    RAISE EXCEPTION 'Enter an amount greater than zero';
  END IF;
  IF v_amount > 1000000 THEN
    RAISE EXCEPTION 'That amount is larger than this form accepts';
  END IF;
  v_method := lower(btrim(coalesce(p_method, '')));
  IF v_method NOT IN ('cash', 'bank', 'online') THEN
    RAISE EXCEPTION 'Choose a payment method';
  END IF;
  v_date := coalesce(p_payment_date, v_payment.payment_date);
  IF v_date > CURRENT_DATE THEN
    RAISE EXCEPTION 'The payment date cannot be in the future';
  END IF;
  v_fine := greatest(coalesce(p_fine, 0), 0);
  v_concession := greatest(coalesce(p_concession, 0), 0);
  v_discount := greatest(coalesce(p_discount, 0), 0);
  v_due := greatest(coalesce(p_due_fee, v_payment.due_fee, 0), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);
  -- How much this correction moves the account. A bigger amount takes the balance
  -- further down; correcting an amount downwards hands the difference back.
  SELECT coalesce(fee_balance, 0) INTO v_balance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_delta := v_amount - coalesce(v_payment.amount, 0);
  v_new_balance := greatest(0, coalesce(v_balance, 0) - v_delta);
  UPDATE public.school_fee_payments
  SET amount = v_amount,
      method = v_method,
      payment_date = v_date,
      remarks = nullif(btrim(coalesce(p_remarks, '')), ''),
      balance_after = v_new_balance,
      due_fee = v_due,
      fine_amount = v_fine,
      concession = v_concession,
      discount = v_discount,
      payable_fee = v_payable,
      updated_at = now(),
      updated_by = auth.uid(),
      edit_count = coalesce(v_payment.edit_count, 0) + 1
  WHERE id = v_payment.id;
  IF v_delta <> 0 THEN
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_payment.student_id, CASE WHEN v_delta > 0 THEN 'payment' ELSE 'reversal' END, abs(v_delta), v_new_balance);
    UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_payment.student_id;
  END IF;
  IF v_payment.challan_id IS NOT NULL THEN
    SELECT coalesce(total, 0) INTO v_challan_total FROM public.school_fee_challans WHERE id = v_payment.challan_id;
    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM public.school_fee_payments
    WHERE challan_id = v_payment.challan_id AND voided = false;
    v_status := CASE
      WHEN v_paid >= v_challan_total THEN 'paid'
      WHEN v_paid > 0 THEN 'partial'
      ELSE 'unpaid'
    END;
    UPDATE public.school_fee_challans SET status = v_status WHERE id = v_payment.challan_id;
  END IF;
  RETURN jsonb_build_object(
    'payment_id', v_payment.id,
    'receipt_number', v_payment.receipt_number,
    'student_id', v_payment.student_id,
    'amount', v_amount,
    'due_fee', v_due,
    'fine_amount', v_fine,
    'concession', v_concession,
    'discount', v_discount,
    'payable_fee', v_payable,
    'balance_after', v_new_balance,
    'challan_status', v_status
  );
END $function$;
CREATE OR REPLACE FUNCTION public.delete_payment_voucher(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_payment public.school_fee_payments%ROWTYPE;
  v_reason text;
  v_balance numeric(10,2);
  v_restore numeric(10,2);
  v_new_balance numeric(10,2);
  v_challan_total numeric(10,2);
  v_paid numeric(10,2);
  v_status text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  IF v_reason IS NULL THEN
    RAISE EXCEPTION 'A reason is required to delete a receipt';
  END IF;
  IF length(v_reason) > 500 THEN
    RAISE EXCEPTION 'That reason is too long';
  END IF;
  SELECT * INTO v_payment FROM public.school_fee_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That receipt no longer exists';
  END IF;
  SELECT coalesce(fee_balance, 0) INTO v_balance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;
  -- Only give back what this receipt actually took off the account. A receipt taken
  -- against an already cleared account removed nothing, so deleting it returns nothing.
  IF v_payment.voided THEN
    v_restore := 0;
  ELSE
    v_restore := least(coalesce(v_payment.amount, 0), greatest(coalesce(v_balance, 0), 0));
  END IF;
  v_new_balance := coalesce(v_balance, 0) + v_restore;
  -- The ledger entry is written before the receipt goes, so the audit trail outlives
  -- the deleted row and names the reason it was removed.
  IF v_restore > 0 THEN
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_payment.student_id, 'reversal', v_restore, v_new_balance);
    UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_payment.student_id;
  END IF;
  DELETE FROM public.school_fee_payments WHERE id = v_payment.id;
  IF v_payment.challan_id IS NOT NULL THEN
    SELECT coalesce(total, 0) INTO v_challan_total FROM public.school_fee_challans WHERE id = v_payment.challan_id;
    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM public.school_fee_payments
    WHERE challan_id = v_payment.challan_id AND voided = false;
    v_status := CASE
      WHEN v_paid >= v_challan_total THEN 'paid'
      WHEN v_paid > 0 THEN 'partial'
      ELSE 'unpaid'
    END;
    UPDATE public.school_fee_challans SET status = v_status WHERE id = v_payment.challan_id;
  END IF;
  RETURN jsonb_build_object(
    'payment_id', v_payment.id,
    'receipt_number', v_payment.receipt_number,
    'student_id', v_payment.student_id,
    'amount', v_payment.amount,
    'restored', v_restore,
    'balance_after', v_new_balance,
    'reason', v_reason
  );
END $function$;
REVOKE EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.school_fee_payments FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.school_fee_payments FROM authenticated;
GRANT SELECT ON public.school_fee_payments TO authenticated;
DROP POLICY IF EXISTS "Fee staff can void fee payments" ON public.school_fee_payments;


DO $$
DECLARE
  new_id uuid := gen_random_uuid();
  pseudo_email text := 'admin@schooldesk.local';
  plain_password text := 'Admin@123';
BEGIN
  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE role = 'admin') THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = pseudo_email) THEN
    RETURN;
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
    pseudo_email, extensions.crypt(plain_password, extensions.gen_salt('bf')),
    now(), now(), now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'role', 'admin'),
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
  INSERT INTO public.user_profiles (id, username, full_name, role, status)
  VALUES (new_id, 'admin', 'School Administrator', 'admin', 'active');
END $$;


CREATE TABLE IF NOT EXISTS public.school_class_off_days (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  off_date date NOT NULL,
  class_name text NOT NULL,
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  CONSTRAINT school_class_off_days_unique UNIQUE (off_date, class_name)
);
CREATE INDEX IF NOT EXISTS school_class_off_days_date_idx ON public.school_class_off_days (off_date);
ALTER TABLE public.school_class_off_days ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_off_days TO authenticated;
DROP POLICY IF EXISTS "Class off days are readable by signed-in users" ON public.school_class_off_days;
CREATE POLICY "Class off days are readable by signed-in users"
ON public.school_class_off_days FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Staff can add class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can add class off days"
ON public.school_class_off_days FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Staff can change class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can change class off days"
ON public.school_class_off_days FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Staff can remove class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can remove class off days"
ON public.school_class_off_days FOR DELETE
TO authenticated
USING (public.is_staff());


DROP FUNCTION IF EXISTS public.record_fee_payment(uuid, numeric, text, date, text, text, text, text);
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
  v_due := greatest(coalesce(p_due_fee, v_balance), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);
  v_new_balance := greatest(0, v_balance - v_amount);
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable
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
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status
  );
END $function$;
REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) TO authenticated;


CREATE OR REPLACE FUNCTION public.assistant_student_results(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_allowed boolean;
  v_staff boolean;
  v_balance numeric;
  v_results jsonb;
BEGIN
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'not_found');
  END IF;
  v_staff := public.is_staff();
  v_allowed := v_staff
    OR public.own_student_id() = p_student_id
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid()
        AND psl.student_id = p_student_id
    );
  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_allowed');
  END IF;
  v_balance := GREATEST(0, COALESCE(v_student.fee_balance, 0));
  IF v_balance > 0 AND NOT v_staff THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'student_name', v_student.full_name,
      'class_name', v_student.class_name,
      'section_name', v_student.section_name,
      'due_amount', v_balance
    );
  END IF;
  SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.exam_name, r.subject_name), '[]'::jsonb)
    INTO v_results
  FROM (
    SELECT et.name AS exam_name,
           es.subject_name,
           m.obtained_marks,
           m.is_absent,
           es.max_marks,
           es.pass_marks
    FROM public.school_exam_marks m
    JOIN public.school_exam_subjects es ON es.id = m.subject_id
    JOIN public.school_exam_types et ON et.id = m.exam_type_id
    WHERE m.student_id = p_student_id
  ) r;
  RETURN jsonb_build_object(
    'blocked', false,
    'student_name', v_student.full_name,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name,
    'due_amount', v_balance,
    'results', v_results
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.assistant_student_results(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assistant_student_results(uuid) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_homework (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL,
  subject_name text NOT NULL,
  title text NOT NULL,
  details text,
  homework_date date NOT NULL DEFAULT CURRENT_DATE,
  due_date date,
  attachment_url text,
  status text NOT NULL DEFAULT 'draft',
  assigned_by uuid,
  assigned_by_name text,
  published_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_status_check CHECK (status IN ('draft', 'published')),
  CONSTRAINT school_homework_title_check CHECK (length(btrim(title)) BETWEEN 2 AND 120),
  CONSTRAINT school_homework_subject_check CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_homework_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_due_check CHECK (due_date IS NULL OR due_date >= homework_date)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_key
  ON public.school_homework (
    lower(btrim(class_name)),
    lower(btrim(section_name)),
    lower(btrim(subject_name)),
    homework_date
  );
CREATE INDEX IF NOT EXISTS school_homework_class_date_idx
  ON public.school_homework (class_name, section_name, homework_date DESC);
CREATE INDEX IF NOT EXISTS school_homework_date_idx
  ON public.school_homework (homework_date DESC);
CREATE TABLE IF NOT EXISTS public.school_homework_completions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id uuid NOT NULL REFERENCES public.school_homework(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending',
  remarks text,
  marked_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_completions_status_check
    CHECK (status IN ('pending', 'submitted', 'late', 'missing'))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_completions_key
  ON public.school_homework_completions (homework_id, student_id);
CREATE INDEX IF NOT EXISTS school_homework_completions_student_idx
  ON public.school_homework_completions (student_id);
CREATE OR REPLACE FUNCTION public.school_homework_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'published' AND NEW.published_at IS NULL THEN
    NEW.published_at := now();
  END IF;
  IF NEW.status = 'draft' THEN
    NEW.published_at := NULL;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_homework_validate() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_homework_validate_trg ON public.school_homework;
CREATE TRIGGER school_homework_validate_trg
  BEFORE INSERT OR UPDATE ON public.school_homework
  FOR EACH ROW EXECUTE FUNCTION public.school_homework_validate();
CREATE OR REPLACE FUNCTION public.portal_homework()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_staff boolean;
  v_students jsonb;
  v_entries jsonb;
BEGIN
  v_staff := public.is_staff();
  -- The records this account is allowed to see: a student's own record, or a
  -- parent's linked children. Staff have the full module and get nothing here.
  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  INTO v_students
  FROM (
    SELECT s.id,
           s.full_name,
           s.class_name,
           s.section_name,
           GREATEST(0, COALESCE(s.fee_balance, 0)) AS due_amount
    FROM public.school_students s
    WHERE s.status = 'active'
      AND (
        s.id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid()
            AND psl.student_id = s.id
        )
      )
  ) t;
  -- A pending balance holds homework back for a parent or a student, exactly as
  -- it does for exam results. Staff are never held back.
  IF NOT v_staff AND EXISTS (
    SELECT 1
    FROM jsonb_array_elements(v_students) AS e
    WHERE (e->>'due_amount')::numeric > 0
  ) THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'students', v_students,
      'due_amount', (
        SELECT COALESCE(SUM((e->>'due_amount')::numeric), 0)
        FROM jsonb_array_elements(v_students) AS e
      ),
      'entries', '[]'::jsonb
    );
  END IF;
  -- Only published homework is ever returned, and only for the classes the
  -- linked records are actually in.
  SELECT COALESCE(jsonb_agg(row_to_json(h) ORDER BY h.homework_date DESC, h.subject_name), '[]'::jsonb)
  INTO v_entries
  FROM (
    SELECT hw.id,
           hw.class_name,
           hw.section_name,
           hw.subject_name,
           hw.title,
           hw.details,
           hw.homework_date,
           hw.due_date,
           hw.attachment_url,
           hw.assigned_by_name,
           hw.published_at,
           hw.created_at,
           COALESCE(
             (SELECT jsonb_agg(jsonb_build_object(
                       'student_id', c.student_id,
                       'status', c.status,
                       'remarks', c.remarks))
              FROM public.school_homework_completions c
              WHERE c.homework_id = hw.id
                AND c.student_id IN (
                  SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_students) AS e
                )),
             '[]'::jsonb
           ) AS completions
    FROM public.school_homework hw
    WHERE hw.status = 'published'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements(v_students) AS e
        WHERE e->>'class_name' = hw.class_name
          AND e->>'section_name' = hw.section_name
      )
      AND hw.homework_date >= (CURRENT_DATE - INTERVAL '60 days')
    ORDER BY hw.homework_date DESC, hw.subject_name
    LIMIT 200
  ) h;
  RETURN jsonb_build_object(
    'blocked', false,
    'students', v_students,
    'entries', v_entries
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.portal_homework() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_homework() TO authenticated;
ALTER TABLE public.school_homework ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_homework_completions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_homework FROM anon, authenticated;
REVOKE ALL ON public.school_homework_completions FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework_completions TO authenticated;
DROP POLICY IF EXISTS "Staff can read homework" ON public.school_homework;
CREATE POLICY "Staff can read homework"
ON public.school_homework FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Teachers can add homework" ON public.school_homework;
CREATE POLICY "Teachers can add homework"
ON public.school_homework FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can edit homework" ON public.school_homework;
CREATE POLICY "Teachers can edit homework"
ON public.school_homework FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can remove homework" ON public.school_homework;
CREATE POLICY "Teachers can remove homework"
ON public.school_homework FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff can read homework completions" ON public.school_homework_completions;
CREATE POLICY "Staff can read homework completions"
ON public.school_homework_completions FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Teachers can record homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can record homework completions"
ON public.school_homework_completions FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can update homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can update homework completions"
ON public.school_homework_completions FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can remove homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can remove homework completions"
ON public.school_homework_completions FOR DELETE
TO authenticated
USING (is_exam_staff());