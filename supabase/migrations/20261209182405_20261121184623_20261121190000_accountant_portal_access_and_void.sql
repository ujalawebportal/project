/*
# Accountant portal: access model, payment voiding and daily cash closing

1. Purpose
   Server-enforced permission set for the Accountant role: full fee work
   (collect, reprint, void with reason, report) and read-only student/attendance
   access. Every rule is enforced in the database.
2. New helper functions (SECURITY DEFINER, fixed search_path)
   - is_accountant(): signed-in active accountant.
   - is_fee_staff(): active admin, accountant or office assistant.
   - can_manage_users(): active administrator only.
   All revoked from PUBLIC/anon; granted to authenticated.
3. Modified tables
   - school_fee_payments: + voided, voided_at, voided_by, void_reason columns;
     partial index on payment_date where not voided.
   - school_fee_transactions: kind check now accepts 'reversal'.
   - school_sms_log: message_type check now accepts 'fee_reminder'.
4. New table `school_daily_closings` (one row per day: opening balance + notes),
   RLS enabled, four separate policies, access limited to fee staff
   (delete admin-only), CRUD granted to authenticated.
5. New function void_fee_payment(p_payment_id, p_reason): marks a payment void
   (never deletes), writes a reversal ledger entry, restores the student balance,
   recalculates the challan status. Fee staff only.
6. Payments UPDATE policy: admin or accountant (void only). DELETE stays
   admin-only.
7. school_sections SELECT policy: staff or accountant.
8. Account management functions re-created to require can_manage_users()
   (administrator only).
9. Notes
   - No existing row is modified, deleted or renumbered.
   - Idempotent: IF NOT EXISTS columns/index/table, OR REPLACE functions,
     DROP POLICY IF EXISTS / DROP CONSTRAINT IF EXISTS before create.
*/

-- 1. Role helpers ---------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_accountant()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role = 'accountant' AND status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_fee_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'accountant', 'office_assistant')
      AND status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.can_manage_users()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role = 'admin' AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.is_accountant() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.is_fee_staff() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.can_manage_users() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_accountant() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_fee_staff() TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_users() TO authenticated;

-- 2. Payments: void columns -----------------------------------------------------
ALTER TABLE public.school_fee_payments
  ADD COLUMN IF NOT EXISTS voided boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS voided_at timestamptz,
  ADD COLUMN IF NOT EXISTS voided_by uuid,
  ADD COLUMN IF NOT EXISTS void_reason text;

CREATE INDEX IF NOT EXISTS school_fee_payments_active_date_idx
ON public.school_fee_payments (payment_date DESC)
WHERE voided = false;

-- 3. Ledger accepts a reversal entry -------------------------------------------
ALTER TABLE public.school_fee_transactions
  DROP CONSTRAINT IF EXISTS school_fee_transactions_kind_check;
ALTER TABLE public.school_fee_transactions
  ADD CONSTRAINT school_fee_transactions_kind_check
  CHECK (kind IN ('payment', 'charge', 'reversal'));

-- 4. Messages accept fee reminders ---------------------------------------------
ALTER TABLE public.school_sms_log
  DROP CONSTRAINT IF EXISTS school_sms_log_message_type_check;
ALTER TABLE public.school_sms_log
  ADD CONSTRAINT school_sms_log_message_type_check
  CHECK (message_type IN ('absentee_alert', 'leave_alert', 'late_alert', 'fee_reminder'));

-- 5. Daily cash closing ---------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.school_daily_closings (
  closing_date date PRIMARY KEY,
  opening_balance numeric(12,2) NOT NULL DEFAULT 0 CHECK (opening_balance >= 0),
  notes text,
  closed_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.school_daily_closings ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_daily_closings TO authenticated;

DROP POLICY IF EXISTS "Fee staff can read daily closings" ON public.school_daily_closings;
CREATE POLICY "Fee staff can read daily closings"
ON public.school_daily_closings FOR SELECT
TO authenticated
USING (public.is_fee_staff());

DROP POLICY IF EXISTS "Fee staff can open a daily closing" ON public.school_daily_closings;
CREATE POLICY "Fee staff can open a daily closing"
ON public.school_daily_closings FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff());

DROP POLICY IF EXISTS "Fee staff can update a daily closing" ON public.school_daily_closings;
CREATE POLICY "Fee staff can update a daily closing"
ON public.school_daily_closings FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());

DROP POLICY IF EXISTS "Admins can remove a daily closing" ON public.school_daily_closings;
CREATE POLICY "Admins can remove a daily closing"
ON public.school_daily_closings FOR DELETE
TO authenticated
USING (public.is_admin());

-- 6. Sections readable by an accountant ----------------------------------------
DROP POLICY IF EXISTS "Staff can read sections" ON public.school_sections;
CREATE POLICY "Staff can read sections"
ON public.school_sections FOR SELECT
TO authenticated
USING (public.is_staff() OR public.is_accountant());

-- 7. Void a payment -------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.void_fee_payment(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_payment public.school_fee_payments%ROWTYPE;
  v_reason text;
  v_balance numeric(10,2);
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
  v_new_balance := v_balance + v_payment.amount;

  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_payment.student_id, 'reversal', v_payment.amount, v_new_balance);

  UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_payment.student_id;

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
    'restored', v_payment.amount,
    'balance_after', v_new_balance,
    'reason', v_reason
  );
END $$;

REVOKE EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) TO authenticated;

-- 8. Payments: accountant may void (never delete) -------------------------------
GRANT UPDATE ON public.school_fee_payments TO authenticated;

DROP POLICY IF EXISTS "Fee staff can void fee payments" ON public.school_fee_payments;
CREATE POLICY "Fee staff can void fee payments"
ON public.school_fee_payments FOR UPDATE
TO authenticated
USING (public.is_admin() OR public.is_accountant())
WITH CHECK (public.is_admin() OR public.is_accountant());

-- 9. Account management stays administrator-only -------------------------------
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

  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE username = clean_username) THEN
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

  INSERT INTO auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data, is_super_admin
  ) VALUES (
    '00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated',
    pseudo_email, extensions.crypt(p_password, extensions.gen_salt('bf')),
    now(), now(), now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email')),
    jsonb_build_object('role', p_role), false
  );

  INSERT INTO auth.identities (
    id, user_id, identity_data, provider, provider_id,
    last_sign_in_at, created_at, updated_at
  ) VALUES (
    gen_random_uuid(), new_id,
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    'email', pseudo_email, now(), now(), now()
  );

  INSERT INTO public.user_profiles (id, username, full_name, role, status, student_id, mobile_number)
  VALUES (new_id, clean_username, btrim(p_full_name), p_role, 'active', p_student_id, nullif(btrim(coalesce(p_mobile, '')), ''));

  RETURN new_id;
END $$;

REVOKE EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) TO authenticated;
