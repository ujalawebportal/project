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


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'applied_amount'
  ) THEN
    ALTER TABLE public.school_fee_payments ADD COLUMN applied_amount numeric(10,2);
  END IF;
END $$;
UPDATE public.school_fee_payments
SET applied_amount = amount
WHERE applied_amount IS NULL;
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
  -- What this receipt actually took off the account. When the student owed less than the
  -- amount handed over, the balance stops at zero and only the owed part is applied.
  v_applied := v_balance - v_new_balance;
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee, applied_amount
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable, v_applied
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
    'challan_status', v_status
  );
END $function$;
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
SET search_path = 'public'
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
  v_applied numeric(10,2);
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
  SELECT coalesce(fee_balance, 0) INTO v_balance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;
  v_delta := v_amount - coalesce(v_payment.amount, 0);
  v_new_balance := greatest(0, coalesce(v_balance, 0) - v_delta);
  -- The account moved by v_delta, so the part of it this receipt applied moves too.
  v_applied := greatest(0, coalesce(v_payment.applied_amount, v_payment.amount, 0) + v_delta);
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
      applied_amount = v_applied,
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
    'applied_amount', v_applied,
    'balance_after', v_new_balance,
    'challan_status', v_status
  );
END $function$;
CREATE OR REPLACE FUNCTION public.delete_payment_voucher(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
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
  -- Give back the amount this receipt itself applied, as recorded when it was taken. A
  -- receipt that was already reversed gives back nothing, because the money was already
  -- handed back once.
  IF v_payment.voided THEN
    v_restore := 0;
  ELSE
    v_restore := greatest(coalesce(v_payment.applied_amount, v_payment.amount, 0), 0);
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
CREATE OR REPLACE FUNCTION public.void_fee_payment(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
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
  -- Only undo the balance this receipt actually removed. A receipt recorded against an
  -- already cleared account removed nothing, so reversing it restores nothing; otherwise
  -- the balance would climb above what the student owes.
  v_restore := greatest(coalesce(v_payment.applied_amount, v_payment.amount, 0), 0);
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
REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.school_fee_payments FROM anon, authenticated;
GRANT SELECT ON public.school_fee_payments TO authenticated;


CREATE OR REPLACE FUNCTION public.resolve_fee_challan(p_code text)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $function$
DECLARE
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_digits text;
  v_month text;
  v_month_key text;
  v_admission text;
  v_id uuid;
BEGIN
  IF v_code = '' THEN
    RETURN NULL;
  END IF;
  -- 1. Exact challan number ("CH-000007").
  SELECT id INTO v_id
  FROM public.school_fee_challans
  WHERE upper(challan_number) = v_code
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;
  -- 2. "CH-<admission digits>-<YYYYMM>": the formatted number printed on a challan that
  --    may not be saved yet, so a printed preview stays scannable.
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
  -- 3. "<admission number>+<fee month>": the barcode code printed on an unsaved preview.
  --    The admission part is matched by digits so "SD-2401+2026-11" and "2401+202611"
  --    both resolve.
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);
    -- Normalise the month to YYYY-MM whether it came in as 2026-11 or 202611.
    IF v_month ~ '^[0-9]{6}$' THEN
      v_month := substr(v_month, 1, 4) || '-' || substr(v_month, 5, 2);
    END IF;
    v_digits := regexp_replace(v_admission, '[^0-9]', '', 'g');
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
      AND c.month = v_month
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;
  -- 4. A bare admission number, matched exactly first ("SD-2401").
  SELECT c.id INTO v_id
  FROM public.school_fee_challans c
  JOIN public.school_students s ON s.id = c.student_id
  WHERE upper(s.admission_number) = v_code
  ORDER BY c.created_at DESC
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;
  -- 5. A bare admission number typed as digits only ("2401"). The non-digits are stripped
  --    from the stored admission number so SD-2401 still matches.
  v_digits := regexp_replace(v_code, '[^0-9]', '', 'g');
  IF v_digits <> '' THEN
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
    ORDER BY c.created_at DESC
    LIMIT 1;
  END IF;
  RETURN v_id;
END $function$;
REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_fee_challan(text) TO authenticated;


CREATE OR REPLACE FUNCTION public.sync_fee_balance_from_challans(p_student_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_challan_total numeric(12,2);
  v_paid numeric(12,2);
  v_owes numeric(12,2);
BEGIN
  -- Total still owed across all this student's challans that are not fully paid.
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
  v_owes := greatest(0, v_challan_total - v_paid);
  UPDATE public.school_students
  SET fee_balance = v_owes
  WHERE id = p_student_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.sync_fee_balance_from_challans(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_fee_balance_from_challans(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.sync_fee_balance_for_many(p_student_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  FOREACH v_id IN ARRAY p_student_ids LOOP
    PERFORM public.sync_fee_balance_from_challans(v_id);
  END LOOP;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.sync_fee_balance_for_many(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_fee_balance_for_many(uuid[]) TO authenticated;
CREATE OR REPLACE FUNCTION public.recompute_student_fee_balance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.sync_fee_balance_from_challans(COALESCE(NEW.student_id, OLD.student_id));
  RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS school_fee_challans_sync_balance ON public.school_fee_challans;
CREATE TRIGGER school_fee_challans_sync_balance
AFTER INSERT OR UPDATE OF total, arrears, concession, late_fine, status, student_id
ON public.school_fee_challans
FOR EACH ROW
EXECUTE FUNCTION public.recompute_student_fee_balance();
DO $$
DECLARE
  v_id uuid;
BEGIN
  FOR v_id IN SELECT id FROM public.school_students LOOP
    PERFORM public.sync_fee_balance_from_challans(v_id);
  END LOOP;
END;
$$;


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


ALTER TABLE school_students
  ADD COLUMN IF NOT EXISTS net_tuition_fee numeric(12,2);
COMMENT ON COLUMN school_students.net_tuition_fee IS
  'Monthly tuition fee after the student concession is deducted (tuition_fee - fee_concession_amount, minimum 0). Excludes lab, transport, admission/misc and exam fees.';
UPDATE school_students
SET net_tuition_fee = GREATEST(0, COALESCE(tuition_fee, 0) - COALESCE(fee_concession_amount, 0))
WHERE tuition_fee IS NOT NULL
  AND net_tuition_fee IS NULL;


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