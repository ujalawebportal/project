CREATE OR REPLACE FUNCTION public.is_exam_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
SELECT EXISTS (
  SELECT 1 FROM public.user_profiles
  WHERE id = auth.uid()
    AND role IN ('admin', 'teacher')
    AND status = 'active'
);
$function$;
REVOKE EXECUTE ON FUNCTION public.is_exam_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_exam_staff() TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_exam_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  period_start date,
  period_end date,
  sort_order integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_types_name_check
    CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  CONSTRAINT school_exam_types_period_check
    CHECK (period_start IS NULL OR period_end IS NULL OR period_end >= period_start)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_types_name_key
  ON public.school_exam_types (lower(btrim(name)));
CREATE TABLE IF NOT EXISTS public.school_exam_subjects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  subject_name text NOT NULL,
  max_marks numeric(6,2) NOT NULL DEFAULT 100,
  pass_marks numeric(6,2) NOT NULL DEFAULT 40,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_subjects_name_check
    CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_exam_subjects_class_check
    CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_exam_subjects_marks_check
    CHECK (max_marks > 0 AND pass_marks >= 0 AND pass_marks <= max_marks)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_subjects_key
  ON public.school_exam_subjects (exam_type_id, lower(btrim(class_name)), lower(btrim(subject_name)));
CREATE INDEX IF NOT EXISTS school_exam_subjects_class_idx
  ON public.school_exam_subjects (exam_type_id, class_name);
CREATE TABLE IF NOT EXISTS public.school_exam_marks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  subject_id uuid NOT NULL REFERENCES public.school_exam_subjects(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  obtained_marks numeric(6,2),
  is_absent boolean NOT NULL DEFAULT false,
  entered_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_marks_obtained_check
    CHECK (obtained_marks IS NULL OR (obtained_marks >= 0 AND obtained_marks <= 1000))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_marks_key
  ON public.school_exam_marks (student_id, subject_id);
CREATE INDEX IF NOT EXISTS school_exam_marks_exam_idx
  ON public.school_exam_marks (exam_type_id, class_name);
CREATE INDEX IF NOT EXISTS school_exam_marks_student_idx
  ON public.school_exam_marks (student_id);
CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  SELECT max_marks INTO v_max
  FROM public.school_exam_subjects
  WHERE id = NEW.subject_id;
  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF NEW.obtained_marks IS NOT NULL AND NEW.obtained_marks > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;
  IF NEW.obtained_marks IS NULL AND NEW.is_absent IS NOT TRUE THEN
    RAISE EXCEPTION 'Enter the marks or mark the student absent';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_exam_marks_validate() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_exam_marks_validate_trg ON public.school_exam_marks;
CREATE TRIGGER school_exam_marks_validate_trg
  BEFORE INSERT OR UPDATE ON public.school_exam_marks
  FOR EACH ROW EXECUTE FUNCTION public.school_exam_marks_validate();
INSERT INTO public.school_exam_types (name, sort_order)
SELECT v.name, v.sort_order
FROM (VALUES ('First Term', 1), ('Mid Term', 2), ('Annual Exam', 3)) AS v(name, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM public.school_exam_types);
ALTER TABLE public.school_exam_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_exam_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_exam_marks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_exam_types FROM anon, authenticated;
REVOKE ALL ON public.school_exam_subjects FROM anon, authenticated;
REVOKE ALL ON public.school_exam_marks FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_types TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_subjects TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_marks TO authenticated;
DROP POLICY IF EXISTS "Staff can read exams" ON public.school_exam_types;
CREATE POLICY "Staff can read exams"
ON public.school_exam_types FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exams" ON public.school_exam_types;
CREATE POLICY "Admins can add exams"
ON public.school_exam_types FOR INSERT
TO authenticated
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exams" ON public.school_exam_types;
CREATE POLICY "Admins can edit exams"
ON public.school_exam_types FOR UPDATE
TO authenticated
USING (is_admin())
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exams" ON public.school_exam_types;
CREATE POLICY "Admins can remove exams"
ON public.school_exam_types FOR DELETE
TO authenticated
USING (is_admin());
DROP POLICY IF EXISTS "Staff can read exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Staff can read exam subjects"
ON public.school_exam_subjects FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can add exam subjects"
ON public.school_exam_subjects FOR INSERT
TO authenticated
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can edit exam subjects"
ON public.school_exam_subjects FOR UPDATE
TO authenticated
USING (is_admin())
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can remove exam subjects"
ON public.school_exam_subjects FOR DELETE
TO authenticated
USING (is_admin());
DROP POLICY IF EXISTS "Staff and the student themselves can read exam marks" ON public.school_exam_marks;
CREATE POLICY "Staff and the student themselves can read exam marks"
ON public.school_exam_marks FOR SELECT
TO authenticated
USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can add exam marks"
ON public.school_exam_marks FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can edit exam marks"
ON public.school_exam_marks FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can remove exam marks"
ON public.school_exam_marks FOR DELETE
TO authenticated
USING (is_exam_staff());


ALTER TABLE public.school_payment_settings
  ADD COLUMN IF NOT EXISTS bank_account_name text NOT NULL DEFAULT '';


CREATE TABLE IF NOT EXISTS public.school_ledger_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  account_type text NOT NULL CHECK (account_type IN ('income', 'expense')),
  is_active boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 100,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_ledger_accounts_type_name_key
  ON public.school_ledger_accounts (account_type, lower(btrim(name)));
INSERT INTO public.school_ledger_accounts (name, account_type, sort_order)
SELECT seed.name, seed.account_type, seed.sort_order
FROM (VALUES
  ('Tuition fee', 'income', 10),
  ('Admission fee', 'income', 20),
  ('Exam fee', 'income', 30),
  ('Transport fee', 'income', 40),
  ('Donations', 'income', 50),
  ('Rent of hall', 'income', 60),
  ('Sale of old furniture', 'income', 70),
  ('Miscellaneous income', 'income', 90),
  ('Salaries', 'expense', 10),
  ('Electricity bill', 'expense', 20),
  ('Water bill', 'expense', 30),
  ('Gas bill', 'expense', 40),
  ('Internet and telephone', 'expense', 50),
  ('Building repairs', 'expense', 60),
  ('Furniture and equipment', 'expense', 70),
  ('Stationery and printing', 'expense', 80),
  ('Examination expenses', 'expense', 90),
  ('Transport and fuel', 'expense', 100),
  ('Cleaning and maintenance', 'expense', 110),
  ('Marketing and advertising', 'expense', 120),
  ('Miscellaneous expense', 'expense', 190)
) AS seed(name, account_type, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM public.school_ledger_accounts);
ALTER TABLE public.school_ledger_accounts ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ledger_accounts TO authenticated;
DROP POLICY IF EXISTS "Staff can read ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Staff can read ledger accounts"
ON public.school_ledger_accounts FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Finance staff can add ledger accounts"
ON public.school_ledger_accounts FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Finance staff can edit ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Finance staff can edit ledger accounts"
ON public.school_ledger_accounts FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Admins can remove ledger accounts"
ON public.school_ledger_accounts FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE TABLE IF NOT EXISTS public.school_expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  expense_date date NOT NULL DEFAULT CURRENT_DATE,
  category_id uuid REFERENCES public.school_ledger_accounts(id) ON DELETE SET NULL,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_mode text NOT NULL DEFAULT 'cash',
  paid_to text,
  reference text,
  description text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_expenses_date_idx ON public.school_expenses (expense_date DESC);
CREATE INDEX IF NOT EXISTS school_expenses_category_idx ON public.school_expenses (category_id);
ALTER TABLE public.school_expenses ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_expenses TO authenticated;
DROP POLICY IF EXISTS "Staff can read expenses" ON public.school_expenses;
CREATE POLICY "Staff can read expenses"
ON public.school_expenses FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add expenses" ON public.school_expenses;
CREATE POLICY "Finance staff can add expenses"
ON public.school_expenses FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff() AND created_by = auth.uid());
DROP POLICY IF EXISTS "Finance staff can edit expenses" ON public.school_expenses;
CREATE POLICY "Finance staff can edit expenses"
ON public.school_expenses FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove expenses" ON public.school_expenses;
CREATE POLICY "Admins can remove expenses"
ON public.school_expenses FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE TABLE IF NOT EXISTS public.school_other_income (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  income_date date NOT NULL DEFAULT CURRENT_DATE,
  category_id uuid REFERENCES public.school_ledger_accounts(id) ON DELETE SET NULL,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_mode text NOT NULL DEFAULT 'cash',
  reference text,
  notes text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_other_income_date_idx ON public.school_other_income (income_date DESC);
CREATE INDEX IF NOT EXISTS school_other_income_category_idx ON public.school_other_income (category_id);
ALTER TABLE public.school_other_income ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_other_income TO authenticated;
DROP POLICY IF EXISTS "Staff can read other income" ON public.school_other_income;
CREATE POLICY "Staff can read other income"
ON public.school_other_income FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add other income" ON public.school_other_income;
CREATE POLICY "Finance staff can add other income"
ON public.school_other_income FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff() AND created_by = auth.uid());
DROP POLICY IF EXISTS "Finance staff can edit other income" ON public.school_other_income;
CREATE POLICY "Finance staff can edit other income"
ON public.school_other_income FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove other income" ON public.school_other_income;
CREATE POLICY "Admins can remove other income"
ON public.school_other_income FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE OR REPLACE FUNCTION public.finance_ledger_entries(p_from date, p_to date)
RETURNS TABLE (
  entry_id bigint,
  entry_date date,
  created_at timestamptz,
  entry_kind text,
  account_id uuid,
  account_name text,
  reference text,
  description text,
  payment_mode text,
  debit numeric,
  credit numeric,
  balance numeric,
  is_voided boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row record;
  v_id bigint := 0;
  v_balance numeric := 0;
  v_debit numeric;
  v_credit numeric;
  v_fee_account uuid;
  v_fee_account_name text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  -- Every fee receipt is filed under the school's tuition head when one exists.
  SELECT a.id, a.name INTO v_fee_account, v_fee_account_name
  FROM public.school_ledger_accounts a
  WHERE a.account_type = 'income' AND lower(btrim(a.name)) = 'tuition fee'
  LIMIT 1;
  FOR v_row IN
    SELECT * FROM (
      SELECT
        p.payment_date AS entry_date,
        p.created_at AS created_at,
        'fee_collection'::text AS entry_kind,
        v_fee_account AS account_id,
        COALESCE(v_fee_account_name, 'Tuition fee') AS account_name,
        p.receipt_number AS reference,
        'Fee collected — ' || COALESCE(s.full_name, 'student')
          || CASE WHEN s.class_name IS NOT NULL THEN ' (' || s.class_name || ')' ELSE '' END AS description,
        p.method AS payment_mode,
        p.amount AS debit,
        0::numeric AS credit,
        p.voided AS is_voided
      FROM public.school_fee_payments p
      LEFT JOIN public.school_students s ON s.id = p.student_id
      WHERE (p_from IS NULL OR p.payment_date >= p_from)
        AND (p_to IS NULL OR p.payment_date <= p_to)
      UNION ALL
      SELECT
        o.income_date,
        o.created_at,
        'other_income'::text,
        o.category_id,
        COALESCE(oa.name, 'Uncategorised income'),
        o.reference,
        COALESCE(NULLIF(btrim(o.notes), ''), 'Other income'),
        o.payment_mode,
        o.amount,
        0::numeric,
        false
      FROM public.school_other_income o
      LEFT JOIN public.school_ledger_accounts oa ON oa.id = o.category_id
      WHERE (p_from IS NULL OR o.income_date >= p_from)
        AND (p_to IS NULL OR o.income_date <= p_to)
      UNION ALL
      SELECT
        e.expense_date,
        e.created_at,
        'expense'::text,
        e.category_id,
        COALESCE(ea.name, 'Uncategorised expense'),
        e.reference,
        COALESCE(NULLIF(btrim(e.description), ''), 'Expense')
          || CASE WHEN e.paid_to IS NOT NULL AND btrim(e.paid_to) <> '' THEN ' — paid to ' || e.paid_to ELSE '' END,
        e.payment_mode,
        0::numeric,
        e.amount,
        false
      FROM public.school_expenses e
      LEFT JOIN public.school_ledger_accounts ea ON ea.id = e.category_id
      WHERE (p_from IS NULL OR e.expense_date >= p_from)
        AND (p_to IS NULL OR e.expense_date <= p_to)
    ) AS ledger_rows
    ORDER BY ledger_rows.entry_date, ledger_rows.created_at
  LOOP
    -- A reversed receipt is shown so the history is complete, but it must not move
    -- the balance: the money was taken in and given back.
    v_debit := CASE WHEN v_row.is_voided THEN 0 ELSE COALESCE(v_row.debit, 0) END;
    v_credit := CASE WHEN v_row.is_voided THEN 0 ELSE COALESCE(v_row.credit, 0) END;
    v_balance := v_balance + v_debit - v_credit;
    v_id := v_id + 1;
    entry_id := v_id;
    entry_date := v_row.entry_date;
    created_at := v_row.created_at;
    entry_kind := v_row.entry_kind;
    account_id := v_row.account_id;
    account_name := v_row.account_name;
    reference := v_row.reference;
    description := v_row.description || CASE WHEN v_row.is_voided THEN ' (reversed)' ELSE '' END;
    payment_mode := v_row.payment_mode;
    debit := v_debit;
    credit := v_credit;
    balance := v_balance;
    is_voided := v_row.is_voided;
    RETURN NEXT;
  END LOOP;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.finance_ledger_entries(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.finance_ledger_entries(date, date) TO authenticated;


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
ALTER TABLE public.school_fee_payments
  ADD COLUMN IF NOT EXISTS voided boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS voided_at timestamptz,
  ADD COLUMN IF NOT EXISTS voided_by uuid,
  ADD COLUMN IF NOT EXISTS void_reason text;
CREATE INDEX IF NOT EXISTS school_fee_payments_active_date_idx
ON public.school_fee_payments (payment_date DESC)
WHERE voided = false;
ALTER TABLE public.school_fee_transactions
  DROP CONSTRAINT IF EXISTS school_fee_transactions_kind_check;
ALTER TABLE public.school_fee_transactions
  ADD CONSTRAINT school_fee_transactions_kind_check
  CHECK (kind IN ('payment', 'charge', 'reversal'));
ALTER TABLE public.school_sms_log
  DROP CONSTRAINT IF EXISTS school_sms_log_message_type_check;
ALTER TABLE public.school_sms_log
  ADD CONSTRAINT school_sms_log_message_type_check
  CHECK (message_type IN ('absentee_alert', 'leave_alert', 'late_alert', 'fee_reminder'));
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
DROP POLICY IF EXISTS "Staff can read sections" ON public.school_sections;
CREATE POLICY "Staff can read sections"
ON public.school_sections FOR SELECT
TO authenticated
USING (public.is_staff() OR public.is_accountant());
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
GRANT UPDATE ON public.school_fee_payments TO authenticated;
DROP POLICY IF EXISTS "Fee staff can void fee payments" ON public.school_fee_payments;
CREATE POLICY "Fee staff can void fee payments"
ON public.school_fee_payments FOR UPDATE
TO authenticated
USING (public.is_admin() OR public.is_accountant())
WITH CHECK (public.is_admin() OR public.is_accountant());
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


REVOKE ALL ON public.school_ledger_accounts FROM anon;
REVOKE ALL ON public.school_expenses FROM anon;
REVOKE ALL ON public.school_other_income FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_ledger_accounts FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_expenses FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_other_income FROM authenticated;


CREATE OR REPLACE FUNCTION public.admin_set_password(
  p_user_id uuid,
  p_password text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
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
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_set_password(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_password(uuid, text) TO authenticated;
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
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change usernames';
  END IF;
  IF length(clean_username) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE username = clean_username AND id <> p_user_id
  ) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;
  UPDATE public.user_profiles SET username = clean_username WHERE id = p_user_id;
  UPDATE auth.users
     SET email = clean_username || '@schooldesk.local', updated_at = now()
   WHERE id = p_user_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_reset_username(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reset_username(uuid, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_set_account_status(
  p_user_id uuid,
  p_status text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  remaining_admins int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change account status';
  END IF;
  IF p_status NOT IN ('active', 'suspended') THEN
    RAISE EXCEPTION 'Account status must be active or suspended';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF p_status = 'suspended' THEN
    IF p_user_id = auth.uid() THEN
      RAISE EXCEPTION 'You cannot suspend your own account';
    END IF;
    SELECT count(*) INTO remaining_admins
      FROM public.user_profiles
     WHERE role = 'admin' AND status = 'active' AND id <> p_user_id;
    IF EXISTS (
      SELECT 1 FROM public.user_profiles
       WHERE id = p_user_id AND role = 'admin' AND status = 'active'
    ) AND remaining_admins = 0 THEN
      RAISE EXCEPTION 'The last administrator account cannot be suspended';
    END IF;
  END IF;
  UPDATE public.user_profiles SET status = p_status WHERE id = p_user_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_set_account_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_account_status(uuid, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_remove_user(p_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove accounts';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot remove your own account';
  END IF;
  DELETE FROM public.user_profiles WHERE id = p_user_id;
  DELETE FROM auth.users WHERE id = p_user_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_remove_user(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_remove_user(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.record_fee_payment(
  p_student_id uuid,
  p_amount numeric DEFAULT NULL,
  p_method text DEFAULT 'cash',
  p_payment_date date DEFAULT NULL,
  p_remarks text DEFAULT NULL,
  p_receipt_number text DEFAULT NULL,
  p_challan_number text DEFAULT NULL,
  p_source text DEFAULT 'manual'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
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
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_balance := coalesce(v_student.fee_balance, 0);
  v_new_balance := greatest(0, v_balance - v_amount);
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source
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
    'balance_after', v_new_balance,
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text) TO authenticated;


CREATE TABLE IF NOT EXISTS school_visiting_cards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  person_name text NOT NULL,
  designation text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  organization text NOT NULL DEFAULT '',
  card_type text NOT NULL DEFAULT 'staff' CHECK (card_type IN ('staff','visitor','guest')),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_visiting_cards ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_visiting_cards FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_visiting_cards FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_visiting_cards TO authenticated;
DROP POLICY IF EXISTS "utility_cards_select_staff" ON school_visiting_cards;
CREATE POLICY "utility_cards_select_staff" ON school_visiting_cards FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_cards_insert_office" ON school_visiting_cards;
CREATE POLICY "utility_cards_insert_office" ON school_visiting_cards FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_cards_update_office" ON school_visiting_cards;
CREATE POLICY "utility_cards_update_office" ON school_visiting_cards FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_cards_delete_admin" ON school_visiting_cards;
CREATE POLICY "utility_cards_delete_admin" ON school_visiting_cards FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_job_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  applicant_name text NOT NULL,
  position_applied text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  applied_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','shortlisted','rejected','hired')),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_job_applications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_job_applications FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_job_applications FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_job_applications TO authenticated;
DROP POLICY IF EXISTS "utility_jobs_select_staff" ON school_job_applications;
CREATE POLICY "utility_jobs_select_staff" ON school_job_applications FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_jobs_insert_office" ON school_job_applications;
CREATE POLICY "utility_jobs_insert_office" ON school_job_applications FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_jobs_update_office" ON school_job_applications;
CREATE POLICY "utility_jobs_update_office" ON school_job_applications FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_jobs_delete_admin" ON school_job_applications;
CREATE POLICY "utility_jobs_delete_admin" ON school_job_applications FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  event_date date NOT NULL,
  end_date date,
  location text NOT NULL DEFAULT '',
  description text,
  event_type text NOT NULL DEFAULT 'other' CHECK (event_type IN ('academic','cultural','sports','meeting','holiday','other')),
  status text NOT NULL DEFAULT 'upcoming' CHECK (status IN ('upcoming','completed','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_events FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_events FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_events TO authenticated;
DROP POLICY IF EXISTS "utility_events_select_staff" ON school_events;
CREATE POLICY "utility_events_select_staff" ON school_events FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_events_insert_office" ON school_events;
CREATE POLICY "utility_events_insert_office" ON school_events FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_events_update_office" ON school_events;
CREATE POLICY "utility_events_update_office" ON school_events FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_events_delete_admin" ON school_events;
CREATE POLICY "utility_events_delete_admin" ON school_events FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  body text NOT NULL DEFAULT '',
  audience text NOT NULL DEFAULT 'all' CHECK (audience IN ('all','staff','students','parents')),
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('normal','important','urgent')),
  start_date date NOT NULL DEFAULT CURRENT_DATE,
  end_date date,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_announcements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_announcements FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_announcements FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_announcements TO authenticated;
DROP POLICY IF EXISTS "utility_ann_select_staff" ON school_announcements;
CREATE POLICY "utility_ann_select_staff" ON school_announcements FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_ann_insert_office" ON school_announcements;
CREATE POLICY "utility_ann_insert_office" ON school_announcements FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_ann_update_office" ON school_announcements;
CREATE POLICY "utility_ann_update_office" ON school_announcements FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_ann_delete_admin" ON school_announcements;
CREATE POLICY "utility_ann_delete_admin" ON school_announcements FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_timetables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL DEFAULT '',
  day_of_week smallint NOT NULL CHECK (day_of_week >= 0 AND day_of_week <= 6),
  period smallint NOT NULL CHECK (period >= 1 AND period <= 12),
  subject text NOT NULL DEFAULT '',
  teacher_name text NOT NULL DEFAULT '',
  start_time text NOT NULL DEFAULT '',
  end_time text NOT NULL DEFAULT '',
  room text NOT NULL DEFAULT '',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
CREATE INDEX IF NOT EXISTS school_timetables_class_day_idx
  ON school_timetables (class_name, section_name, day_of_week, period);
ALTER TABLE school_timetables ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_timetables FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_timetables FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_timetables TO authenticated;
DROP POLICY IF EXISTS "utility_tt_select_staff" ON school_timetables;
CREATE POLICY "utility_tt_select_staff" ON school_timetables FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_tt_insert_office" ON school_timetables;
CREATE POLICY "utility_tt_insert_office" ON school_timetables FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
));
DROP POLICY IF EXISTS "utility_tt_update_office" ON school_timetables;
CREATE POLICY "utility_tt_update_office" ON school_timetables FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
));
DROP POLICY IF EXISTS "utility_tt_delete_admin" ON school_timetables;
CREATE POLICY "utility_tt_delete_admin" ON school_timetables FOR DELETE
TO authenticated USING (is_admin());