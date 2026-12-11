CREATE TABLE IF NOT EXISTS public.school_fee_structures (
  class_name text PRIMARY KEY,
  tuition_fee numeric(10,2) NOT NULL DEFAULT 0 CHECK (tuition_fee >= 0),
  admission_misc numeric(10,2) NOT NULL DEFAULT 0 CHECK (admission_misc >= 0),
  exam_lab numeric(10,2) NOT NULL DEFAULT 0 CHECK (exam_lab >= 0),
  transport numeric(10,2) NOT NULL DEFAULT 0 CHECK (transport >= 0),
  late_fine numeric(10,2) NOT NULL DEFAULT 0 CHECK (late_fine >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_fee_structures ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_fee_structures TO authenticated;
DROP POLICY IF EXISTS "Staff can read fee structure" ON public.school_fee_structures;
CREATE POLICY "Staff can read fee structure"
ON public.school_fee_structures FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Admins can add fee structure" ON public.school_fee_structures;
CREATE POLICY "Admins can add fee structure"
ON public.school_fee_structures FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can edit fee structure" ON public.school_fee_structures;
CREATE POLICY "Admins can edit fee structure"
ON public.school_fee_structures FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can remove fee structure" ON public.school_fee_structures;
CREATE POLICY "Admins can remove fee structure"
ON public.school_fee_structures FOR DELETE
TO authenticated
USING (public.is_admin());
INSERT INTO public.school_fee_structures (class_name, tuition_fee, admission_misc, exam_lab, transport, late_fine)
SELECT 'Class ' || series.n, 1500 + (series.n - 1) * 150, 500, 300, 0, 100
FROM generate_series(1, 10) AS series(n)
ON CONFLICT (class_name) DO NOTHING;
CREATE TABLE IF NOT EXISTS public.school_fee_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  receipt_number text NOT NULL,
  amount numeric(10,2) NOT NULL CHECK (amount > 0),
  method text NOT NULL DEFAULT 'cash' CHECK (method IN ('cash', 'bank', 'online')),
  payment_date date NOT NULL DEFAULT CURRENT_DATE,
  remarks text,
  balance_after numeric(10,2) NOT NULL CHECK (balance_after >= 0),
  recorded_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_fee_payments_receipt_key
ON public.school_fee_payments (receipt_number);
CREATE INDEX IF NOT EXISTS school_fee_payments_student_idx
ON public.school_fee_payments (student_id, payment_date DESC);
CREATE INDEX IF NOT EXISTS school_fee_payments_date_idx
ON public.school_fee_payments (payment_date DESC);
ALTER TABLE public.school_fee_payments ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON public.school_fee_payments TO authenticated;
DROP POLICY IF EXISTS "Staff can read fee payments" ON public.school_fee_payments;
CREATE POLICY "Staff can read fee payments"
ON public.school_fee_payments FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Staff can record fee payments" ON public.school_fee_payments;
CREATE POLICY "Staff can record fee payments"
ON public.school_fee_payments FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Admins can correct fee payments" ON public.school_fee_payments;
CREATE POLICY "Admins can correct fee payments"
ON public.school_fee_payments FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can remove fee payments" ON public.school_fee_payments;
CREATE POLICY "Admins can remove fee payments"
ON public.school_fee_payments FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE TABLE IF NOT EXISTS public.school_fee_challans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  class_name text,
  section_name text,
  month text NOT NULL,
  due_date date NOT NULL,
  tuition_fee numeric(10,2) NOT NULL DEFAULT 0,
  admission_misc numeric(10,2) NOT NULL DEFAULT 0,
  exam_lab numeric(10,2) NOT NULL DEFAULT 0,
  transport numeric(10,2) NOT NULL DEFAULT 0,
  arrears numeric(10,2) NOT NULL DEFAULT 0,
  concession numeric(10,2) NOT NULL DEFAULT 0,
  late_fine numeric(10,2) NOT NULL DEFAULT 0,
  total numeric(10,2) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'unpaid' CHECK (status IN ('unpaid', 'partial', 'paid')),
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_fee_challans_student_month_key
ON public.school_fee_challans (student_id, month);
CREATE INDEX IF NOT EXISTS school_fee_challans_month_idx
ON public.school_fee_challans (month, status);
ALTER TABLE public.school_fee_challans ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON public.school_fee_challans TO authenticated;
DROP POLICY IF EXISTS "Staff can read challans" ON public.school_fee_challans;
CREATE POLICY "Staff can read challans"
ON public.school_fee_challans FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Staff can generate challans" ON public.school_fee_challans;
CREATE POLICY "Staff can generate challans"
ON public.school_fee_challans FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Staff can update challans" ON public.school_fee_challans;
CREATE POLICY "Staff can update challans"
ON public.school_fee_challans FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Admins can remove challans" ON public.school_fee_challans;
CREATE POLICY "Admins can remove challans"
ON public.school_fee_challans FOR DELETE
TO authenticated
USING (public.is_admin());
DO $$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.school_sms_log'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%message_type%'
  LOOP
    EXECUTE format('ALTER TABLE public.school_sms_log DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE public.school_sms_log
  ADD CONSTRAINT school_sms_log_message_type_check
  CHECK (message_type IN ('absentee_alert', 'leave_alert', 'late_alert', 'fee_reminder'));
CREATE OR REPLACE FUNCTION public.record_fee_payment(
  p_student_id uuid,
  p_amount numeric,
  p_method text,
  p_payment_date date,
  p_remarks text,
  p_receipt_number text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_method text;
  v_receipt text;
  v_payment_date date;
  v_balance numeric(10,2);
  v_new_balance numeric(10,2);
  v_payment_id uuid;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Enter an amount greater than zero';
  END IF;
  IF p_amount > 1000000 THEN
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
  v_new_balance := greatest(0, v_balance - p_amount);
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after, recorded_by
  ) VALUES (
    v_student.id, v_receipt, p_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid()
  )
  RETURNING id INTO v_payment_id;
  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_student.id, 'payment', p_amount, v_new_balance);
  UPDATE public.school_students SET fee_balance = v_new_balance WHERE id = v_student.id;
  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'receipt_number', v_receipt,
    'amount', p_amount,
    'balance_after', v_new_balance,
    'payment_date', v_payment_date,
    'method', v_method
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text) TO authenticated;


CREATE OR REPLACE FUNCTION public.create_fee_reminder_notification(
  p_student_id uuid,
  p_due_amount numeric,
  p_reminder_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_date date;
  v_title text;
  v_body text;
  v_notification_id uuid;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_date := coalesce(p_reminder_date, CURRENT_DATE);
  v_title := 'Fee reminder — ' || to_char(v_date, 'DD Mon YYYY');
  v_body := format(
    'Dear Parent, the fee account for %s (%s · Section %s) has an outstanding balance of Rs %s. Kindly clear the dues at the school office at your earliest convenience. Thank you.',
    v_student.full_name,
    v_student.class_name,
    v_student.section_name,
    to_char(p_due_amount, 'FM999,999,999')
  );
  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, created_by
  )
  VALUES (
    p_student_id, 'fee_reminder', v_title, v_body, v_date, auth.uid()
  )
  ON CONFLICT (student_id, notification_type, attendance_date)
  DO UPDATE SET
    title = EXCLUDED.title,
    body = EXCLUDED.body,
    created_by = EXCLUDED.created_by,
    created_at = now()
  RETURNING id INTO v_notification_id;
  RETURN v_notification_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.create_fee_reminder_notification(uuid, numeric, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_reminder_notification(uuid, numeric, date) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_payment_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  easypaisa_account_no text,
  easypaisa_account_name text,
  bank_name text,
  bank_account_no text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.school_payment_settings (id) VALUES (1)
ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.school_payment_settings ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.school_payment_settings TO authenticated;
DROP POLICY IF EXISTS "Staff can read payment settings" ON public.school_payment_settings;
CREATE POLICY "Staff can read payment settings"
ON public.school_payment_settings FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Admins can add payment settings" ON public.school_payment_settings;
CREATE POLICY "Admins can add payment settings"
ON public.school_payment_settings FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can edit payment settings" ON public.school_payment_settings;
CREATE POLICY "Admins can edit payment settings"
ON public.school_payment_settings FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
CREATE SEQUENCE IF NOT EXISTS public.school_fee_challan_number_seq;
GRANT USAGE ON SEQUENCE public.school_fee_challan_number_seq TO authenticated;
ALTER TABLE public.school_fee_challans ADD COLUMN IF NOT EXISTS challan_number text;
UPDATE public.school_fee_challans
SET challan_number = 'CH-' || to_char(nextval('public.school_fee_challan_number_seq'), 'FM000000')
WHERE challan_number IS NULL OR btrim(challan_number) = '';
CREATE UNIQUE INDEX IF NOT EXISTS school_fee_challans_number_key
ON public.school_fee_challans (challan_number);
CREATE OR REPLACE FUNCTION public.assign_fee_challan_number()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.challan_number IS NULL OR btrim(NEW.challan_number) = '' THEN
    NEW.challan_number := 'CH-' || to_char(nextval('public.school_fee_challan_number_seq'), 'FM000000');
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS school_fee_challans_assign_number ON public.school_fee_challans;
CREATE TRIGGER school_fee_challans_assign_number
BEFORE INSERT ON public.school_fee_challans
FOR EACH ROW EXECUTE FUNCTION public.assign_fee_challan_number();
ALTER TABLE public.school_fee_payments
  ADD COLUMN IF NOT EXISTS challan_id uuid REFERENCES public.school_fee_challans(id) ON DELETE SET NULL;
ALTER TABLE public.school_fee_payments ADD COLUMN IF NOT EXISTS challan_number text;
ALTER TABLE public.school_fee_payments ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'manual';
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_fee_payments_source_check'
  ) THEN
    ALTER TABLE public.school_fee_payments
      ADD CONSTRAINT school_fee_payments_source_check CHECK (source IN ('manual', 'scan'));
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS school_fee_payments_challan_idx
ON public.school_fee_payments (challan_id);
CREATE OR REPLACE FUNCTION public.resolve_fee_challan(p_code text)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_admission text;
  v_month text;
  v_id uuid;
BEGIN
  IF v_code = '' THEN
    RETURN NULL;
  END IF;
  SELECT id INTO v_id
  FROM public.school_fee_challans
  WHERE upper(challan_number) = v_code
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;
  -- "<admission number>+<fee month>": the code printed on a challan that has not
  -- been saved yet, so staff can still scan it straight off the preview.
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE upper(s.admission_number) = v_admission
      AND c.month = v_month
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;
  -- A bare admission number resolves to that student's newest challan.
  SELECT c.id INTO v_id
  FROM public.school_fee_challans c
  JOIN public.school_students s ON s.id = c.student_id
  WHERE upper(s.admission_number) = v_code
  ORDER BY c.created_at DESC
  LIMIT 1;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.lookup_fee_challan(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
  v_challan public.school_fee_challans%ROWTYPE;
  v_student public.school_students%ROWTYPE;
  v_paid numeric(10,2);
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_id := public.resolve_fee_challan(p_code);
  IF v_id IS NULL THEN
    RETURN jsonb_build_object('found', false, 'reason', 'No fee challan matches that code.');
  END IF;
  SELECT * INTO v_challan FROM public.school_fee_challans WHERE id = v_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'reason', 'No fee challan matches that code.');
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = v_challan.student_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'reason', 'The student on that challan is no longer on the roster.');
  END IF;
  v_paid := coalesce((
    SELECT sum(amount) FROM public.school_fee_payments WHERE challan_id = v_id
  ), 0);
  RETURN jsonb_build_object(
    'found', true,
    'challan_id', v_challan.id,
    'challan_number', v_challan.challan_number,
    'month', v_challan.month,
    'due_date', v_challan.due_date,
    'total', v_challan.total,
    'status', v_challan.status,
    'paid', v_paid,
    'remaining', greatest(0, coalesce(v_challan.total, 0) - v_paid),
    'student_id', v_student.id,
    'student_name', v_student.full_name,
    'admission_number', v_student.admission_number,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name,
    'fee_balance', coalesce(v_student.fee_balance, 0)
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.lookup_fee_challan(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lookup_fee_challan(text) TO authenticated;
DROP FUNCTION IF EXISTS public.record_fee_payment(uuid, numeric, text, date, text, text);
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
  -- A scanned code ties this payment to one challan.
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
      SELECT sum(amount) FROM public.school_fee_payments WHERE challan_id = v_challan_id
    ), 0);
    v_remaining := greatest(0, coalesce(v_challan.total, 0) - v_paid);
  END IF;
  -- With no amount given, collect whatever is left on the challan.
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
  -- The challan status always reflects the payments actually recorded against it.
  IF v_challan_id IS NOT NULL THEN
    v_paid := coalesce((
      SELECT sum(amount) FROM public.school_fee_payments WHERE challan_id = v_challan_id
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


DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='school_students'
                 AND column_name='fee_opening_balance') THEN
    ALTER TABLE public.school_students ADD COLUMN fee_opening_balance numeric(12,2) NOT NULL DEFAULT 0;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='school_students'
                 AND column_name='fee_opening_balance_date') THEN
    ALTER TABLE public.school_students ADD COLUMN fee_opening_balance_date date;
  END IF;
END $$;
CREATE TABLE IF NOT EXISTS public.school_fee_adjustments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  adjustment_type text NOT NULL CHECK (adjustment_type IN ('concession','discount','write_off','correction','scholarship')),
  amount numeric(12,2) NOT NULL,
  reason text,
  effective_date date NOT NULL DEFAULT CURRENT_DATE,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_fee_adjustments_student_idx
  ON public.school_fee_adjustments (student_id, effective_date DESC);
ALTER TABLE public.school_fee_adjustments ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_fee_adjustments TO authenticated;
GRANT ALL ON public.school_fee_adjustments TO service_role;
DROP POLICY IF EXISTS "fee_adjustments_staff_select" ON public.school_fee_adjustments;
CREATE POLICY "fee_adjustments_staff_select" ON public.school_fee_adjustments
  FOR SELECT TO authenticated
  USING (public.is_fee_staff());
DROP POLICY IF EXISTS "fee_adjustments_family_select" ON public.school_fee_adjustments;
CREATE POLICY "fee_adjustments_family_select" ON public.school_fee_adjustments
  FOR SELECT TO authenticated
  USING (
    student_id = public.own_student_id()
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid() AND psl.student_id = school_fee_adjustments.student_id
    )
  );
CREATE OR REPLACE FUNCTION public.sync_fee_balance_from_challans(p_student_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_challan_total numeric(12,2);
  v_paid numeric(12,2);
  v_opening numeric(12,2);
  v_adjustments numeric(12,2);
  v_owes numeric(12,2);
BEGIN
  -- Total still owed across this student's challans that are not fully paid.
  SELECT
    coalesce(sum(
      CASE
        WHEN c.status = 'paid' THEN 0
        ELSE greatest(coalesce(c.total, 0), 0)
      END
    ), 0)
  INTO v_challan_total
  FROM public.school_fee_challans c
  WHERE c.student_id = p_student_id;
  -- Money already received against those challans (non-voided receipts only).
  SELECT coalesce(sum(p.amount), 0)
  INTO v_paid
  FROM public.school_fee_payments p
  WHERE p.student_id = p_student_id
    AND p.voided = false
    AND p.challan_id IS NOT NULL;
  -- Dues carried forward plus any adjustments (a negative adjustment reduces dues).
  SELECT coalesce(fee_opening_balance, 0) INTO v_opening
  FROM public.school_students WHERE id = p_student_id;
  SELECT coalesce(sum(a.amount), 0) INTO v_adjustments
  FROM public.school_fee_adjustments a
  WHERE a.student_id = p_student_id;
  v_owes := greatest(0, coalesce(v_opening, 0) + v_challan_total - v_paid + coalesce(v_adjustments, 0));
  UPDATE public.school_students
  SET fee_balance = v_owes
  WHERE id = p_student_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.create_fee_adjustment(
  p_student_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_reason text DEFAULT NULL,
  p_effective_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_adjustment_type NOT IN ('concession','discount','write_off','correction','scholarship') THEN
    RAISE EXCEPTION 'Invalid adjustment type';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Enter an adjustment amount';
  END IF;
  IF abs(p_amount) > 10000000 THEN
    RAISE EXCEPTION 'That adjustment amount is too large';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  INSERT INTO public.school_fee_adjustments (student_id, adjustment_type, amount, reason, effective_date, created_by)
  VALUES (p_student_id, p_adjustment_type, p_amount, nullif(btrim(coalesce(p_reason, '')), ''), coalesce(p_effective_date, CURRENT_DATE), auth.uid())
  RETURNING id INTO v_id;
  PERFORM public.sync_fee_balance_from_challans(p_student_id);
  RETURN v_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.delete_fee_adjustment(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student uuid;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  DELETE FROM public.school_fee_adjustments WHERE id = p_id RETURNING student_id INTO v_student;
  IF v_student IS NOT NULL THEN
    PERFORM public.sync_fee_balance_from_challans(v_student);
  END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.set_fee_opening_balance(
  p_student_id uuid,
  p_amount numeric,
  p_as_of date DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_amount IS NULL OR p_amount < 0 OR p_amount > 10000000 THEN
    RAISE EXCEPTION 'Enter a valid opening balance';
  END IF;
  UPDATE public.school_students
  SET fee_opening_balance = p_amount,
      fee_opening_balance_date = CASE WHEN p_amount > 0 THEN coalesce(p_as_of, CURRENT_DATE) ELSE NULL END
  WHERE id = p_student_id;
  PERFORM public.sync_fee_balance_from_challans(p_student_id);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_fee_adjustment(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_fee_opening_balance(uuid, numeric, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_fee_adjustment(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_fee_opening_balance(uuid, numeric, date) TO authenticated;


CREATE OR REPLACE FUNCTION public.fee_challan_number_for(p_student_id uuid, p_month text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_admission text;
  v_month text;
  v_base text;
  v_existing text;
  v_candidate text;
  v_suffix integer := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  SELECT regexp_replace(coalesce(admission_number, ''), '[^0-9]', '', 'g')
    INTO v_admission
  FROM public.school_students
   WHERE id = p_student_id;
  IF coalesce(v_admission, '') = '' THEN
    RAISE EXCEPTION 'That student has no admission number, so a challan number cannot be built';
  END IF;
  v_month := nullif(btrim(coalesce(p_month, '')), '');
  IF v_month IS NULL THEN
    v_month := to_char(CURRENT_DATE, 'YYYY-MM');
  END IF;
  IF v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RAISE EXCEPTION 'That fee month is not valid';
  END IF;
  v_base := 'CH-' || v_admission || '-' || replace(v_month, '-', '');
  -- A challan already issued for this student and month keeps the number it was
  -- printed with.
  SELECT challan_number
    INTO v_existing
    FROM public.school_fee_challans
   WHERE student_id = p_student_id
     AND month = v_month
   LIMIT 1;
  IF coalesce(btrim(v_existing), '') <> '' THEN
    RETURN v_existing;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(v_base));
  v_candidate := v_base;
  WHILE EXISTS (
    SELECT 1 FROM public.school_fee_challans WHERE upper(challan_number) = v_candidate
  ) LOOP
    v_suffix := v_suffix + 1;
    v_candidate := v_base || '-' || lpad(v_suffix::text, 2, '0');
  END LOOP;
  RETURN v_candidate;
END $$;
REVOKE EXECUTE ON FUNCTION public.fee_challan_number_for(uuid, text) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.next_fee_challan_number(p_student_id uuid, p_month text DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN public.fee_challan_number_for(p_student_id, p_month);
END $$;
REVOKE EXECUTE ON FUNCTION public.next_fee_challan_number(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.next_fee_challan_number(uuid, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.assign_fee_challan_number()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.challan_number IS NULL OR btrim(NEW.challan_number) = '' THEN
    NEW.challan_number := public.fee_challan_number_for(NEW.student_id, NEW.month);
  END IF;
  RETURN NEW;
END $$;
DROP SEQUENCE IF EXISTS public.school_fee_challan_number_seq;


ALTER TABLE school_students
  ADD COLUMN IF NOT EXISTS net_tuition_fee numeric(12,2);
COMMENT ON COLUMN school_students.net_tuition_fee IS
  'Monthly tuition fee after the student concession is deducted (tuition_fee - fee_concession_amount, minimum 0). Excludes lab, transport, admission/misc and exam fees.';
UPDATE school_students
SET net_tuition_fee = GREATEST(0, COALESCE(tuition_fee, 0) - COALESCE(fee_concession_amount, 0))
WHERE tuition_fee IS NOT NULL
  AND net_tuition_fee IS NULL;


CREATE OR REPLACE FUNCTION public.resolve_fee_challan(p_code text)
RETURNS uuid
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_admission text;
  v_month text;
  v_id uuid;
  v_digits text;
  v_month_key text;
BEGIN
  IF v_code = '' THEN
    RETURN NULL;
  END IF;
  SELECT id INTO v_id
  FROM public.school_fee_challans
  WHERE upper(challan_number) = v_code
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;
  -- "CH-<admission digits>-<YYYYMM>": the formatted number printed on a challan that
  -- may not be saved yet, so a printed preview stays scannable.
  IF v_code ~ '^CH-[0-9]+-[0-9]{6}$' THEN
    v_digits := split_part(v_code, '-', 2);
    v_month_key := split_part(v_code, '-', 3);
    v_month := substr(v_month_key, 1, 4) || '-' || substr(v_month_key, 5, 2);
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
      AND c.month = v_month
    ORDER BY c.created_at DESC
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;
  -- "<admission number>+<fee month>": the code printed on a challan that has not
  -- been saved yet, so staff can still scan it straight off the preview.
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE upper(s.admission_number) = v_admission
      AND c.month = v_month
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;
  -- A bare admission number resolves to that student's newest challan.
  SELECT c.id INTO v_id
  FROM public.school_fee_challans c
  JOIN public.school_students s ON s.id = c.student_id
  WHERE upper(s.admission_number) = v_code
  ORDER BY c.created_at DESC
  LIMIT 1;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon, authenticated;


CREATE TABLE IF NOT EXISTS public.school_fee_discount_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sibling_order integer NOT NULL,
  discount_percentage numeric(5,2) NOT NULL,
  label text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_discount_rules_order_check CHECK (sibling_order >= 2 AND sibling_order <= 20),
  CONSTRAINT school_fee_discount_rules_percentage_check CHECK (discount_percentage >= 0 AND discount_percentage <= 100)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_fee_discount_rules_order_key
  ON public.school_fee_discount_rules (sibling_order);
ALTER TABLE public.school_fee_discount_rules ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_fee_discount_rules TO authenticated;
DROP POLICY IF EXISTS "school_fee_discount_rules_select_staff" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_select_staff"
ON public.school_fee_discount_rules FOR SELECT
TO authenticated
USING (public.is_fee_staff());
DROP POLICY IF EXISTS "school_fee_discount_rules_insert_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_insert_admin"
ON public.school_fee_discount_rules FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "school_fee_discount_rules_update_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_update_admin"
ON public.school_fee_discount_rules FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "school_fee_discount_rules_delete_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_delete_admin"
ON public.school_fee_discount_rules FOR DELETE
TO authenticated
USING (public.is_admin());
INSERT INTO public.school_fee_discount_rules (sibling_order, discount_percentage, label)
VALUES
  (2, 10, 'Second child'),
  (3, 15, 'Third child'),
  (4, 20, 'Fourth child onwards')
ON CONFLICT (sibling_order) DO NOTHING;
ALTER TABLE public.school_students
  ADD COLUMN IF NOT EXISTS sibling_discount_percentage numeric(5,2);
COMMENT ON COLUMN public.school_students.sibling_discount_percentage IS
  'The sibling discount percentage granted to this student, taken from the family group they belong to. Null means no sibling discount was applied.';


CREATE TABLE IF NOT EXISTS public.school_staff_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  attendance_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL,
  note text,
  marked_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_attendance_status_check
    CHECK (status IN ('present', 'absent', 'late', 'leave')),
  CONSTRAINT school_staff_attendance_note_check
    CHECK (note IS NULL OR length(note) <= 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_staff_attendance_staff_day_key
  ON public.school_staff_attendance (staff_user_id, attendance_date);
CREATE INDEX IF NOT EXISTS school_staff_attendance_day_idx
  ON public.school_staff_attendance (attendance_date);
ALTER TABLE public.school_staff_attendance ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_staff_attendance FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_staff_attendance TO authenticated;
DROP POLICY IF EXISTS "school_staff_attendance_select_staff" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_select_staff"
ON public.school_staff_attendance FOR SELECT
TO authenticated
USING (public.is_staff() OR staff_user_id = auth.uid());
DROP POLICY IF EXISTS "school_staff_attendance_insert_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_insert_admin"
ON public.school_staff_attendance FOR INSERT
TO authenticated
WITH CHECK (public.is_admin() AND status IN ('present', 'absent', 'late', 'leave'));
DROP POLICY IF EXISTS "school_staff_attendance_update_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_update_admin"
ON public.school_staff_attendance FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin() AND status IN ('present', 'absent', 'late', 'leave'));
DROP POLICY IF EXISTS "school_staff_attendance_delete_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_delete_admin"
ON public.school_staff_attendance FOR DELETE
TO authenticated
USING (public.is_admin());
COMMENT ON TABLE public.school_staff_attendance IS
  'One daily attendance record per staff login. Written by administrators only; readable by any active staff member.';
COMMENT ON COLUMN public.school_staff_attendance.status IS
  'present, absent, late or leave. A late arrival still counts as a day in school; leave is approved absence.';


ALTER TABLE public.school_portal_notifications
  ADD COLUMN IF NOT EXISTS challan_id uuid;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_portal_notifications_challan_id_fkey'
  ) THEN
    ALTER TABLE public.school_portal_notifications
      ADD CONSTRAINT school_portal_notifications_challan_id_fkey
      FOREIGN KEY (challan_id) REFERENCES public.school_fee_challans(id) ON DELETE CASCADE;
  END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS school_portal_notifications_challan_key
  ON public.school_portal_notifications (challan_id);
CREATE OR REPLACE FUNCTION public.notify_parent_of_fee_challan()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_month_label text;
  v_title text;
  v_body text;
BEGIN
  IF coalesce(NEW.total, 0) <= 0 THEN
    RETURN NEW;
  END IF;
  IF NEW.month ~ '^[0-9]{4}-[0-9]{2}$' THEN
    v_month_label := trim(to_char(to_date(NEW.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
  ELSE
    v_month_label := coalesce(nullif(btrim(NEW.month), ''), 'this month');
  END IF;
  v_title := 'Fee challan for ' || v_month_label;
  v_body := format(
    'A fee challan of Rs %s for %s has been issued for %s. Please pay by %s.%s',
    to_char(NEW.total, 'FM999,999,999'),
    v_month_label,
    NEW.student_name,
    to_char(NEW.due_date, 'DD Mon YYYY'),
    CASE
      WHEN coalesce(btrim(NEW.challan_number), '') = '' THEN ''
      ELSE ' Challan no. ' || NEW.challan_number || '.'
    END
  );
  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, challan_id, created_by
  )
  VALUES (
    NEW.student_id, 'fee_challan', v_title, v_body, NULL, NEW.id, coalesce(NEW.created_by, auth.uid())
  )
  ON CONFLICT (challan_id) DO UPDATE
    SET title = EXCLUDED.title,
        body = EXCLUDED.body,
        student_id = EXCLUDED.student_id;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.notify_parent_of_fee_challan() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_fee_challans_notify_parent ON public.school_fee_challans;
CREATE TRIGGER school_fee_challans_notify_parent
AFTER INSERT OR UPDATE OF total, due_date ON public.school_fee_challans
FOR EACH ROW EXECUTE FUNCTION public.notify_parent_of_fee_challan();
DROP POLICY IF EXISTS "Students and parents can read their challans" ON public.school_fee_challans;
CREATE POLICY "Students and parents can read their challans"
ON public.school_fee_challans FOR SELECT
TO authenticated
USING (
  school_fee_challans.student_id = public.own_student_id()
  OR EXISTS (
    SELECT 1 FROM public.parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_fee_challans.student_id
  )
);
DROP POLICY IF EXISTS "Signed-in users can read payment settings" ON public.school_payment_settings;
CREATE POLICY "Signed-in users can read payment settings"
ON public.school_payment_settings FOR SELECT
TO authenticated
USING (true);
INSERT INTO public.school_portal_notifications (
  student_id, notification_type, title, body, attendance_date, challan_id, created_by
)
SELECT
  c.student_id,
  'fee_challan',
  'Fee challan for ' || CASE
    WHEN c.month ~ '^[0-9]{4}-[0-9]{2}$'
      THEN trim(to_char(to_date(c.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'))
    ELSE coalesce(nullif(btrim(c.month), ''), 'this month')
  END,
  format(
    'A fee challan of Rs %s for %s has been issued for %s. Please pay by %s.%s',
    to_char(c.total, 'FM999,999,999'),
    CASE
      WHEN c.month ~ '^[0-9]{4}-[0-9]{2}$'
        THEN trim(to_char(to_date(c.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'))
      ELSE coalesce(nullif(btrim(c.month), ''), 'this month')
    END,
    c.student_name,
    to_char(c.due_date, 'DD Mon YYYY'),
    CASE
      WHEN coalesce(btrim(c.challan_number), '') = '' THEN ''
      ELSE ' Challan no. ' || c.challan_number || '.'
    END
  ),
  NULL,
  c.id,
  c.created_by
FROM public.school_fee_challans c
WHERE coalesce(c.total, 0) > 0
ON CONFLICT (challan_id) DO NOTHING;


REVOKE EXECUTE ON FUNCTION public.assign_fee_challan_number() FROM PUBLIC, anon, authenticated;