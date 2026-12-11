/*
# Advance Fee Auto-Deduction in Monthly Vouchers + Void/Delete Advance Restoration

## What this does in plain English

1. When the monthly voucher generation runs, it now automatically deducts each student's
   advance balance against their new voucher. If the advance covers the full voucher, the
   voucher is marked Paid. If it covers part, the advance is applied and the remaining
   voucher total is the net payable due.

2. Reversing (voiding) or deleting a receipt that credited an advance now gives that
   advance back, and reversing a receipt that consumed an existing advance restores it.
   Previously, voiding only restored the fee balance and silently lost the advance.

3. The `record_fee_payment` function now sets `applied_amount` to the total that actually
   reduced the fee balance (cash to dues + advance applied), so voids and deletes restore
   the correct figure.

## 1. Rewritten `apply_advance_to_challan`

Now accepts an optional `p_challan_id` and `p_challan_number`. Instead of directly
manipulating `fee_balance`, it inserts a payment row with `source = 'advance_deduction'`
so the existing challan-balance trigger machinery handles `fee_balance` naturally. The
challan status is updated to 'paid' or 'partial' based on the total paid. The student's
`advance_balance` is reduced by the applied amount.

## 2. Updated `record_fee_payment`

Now sets `applied_amount = v_cash_to_dues + v_advance_applied` on the payment row, so the
void/delete functions know exactly how much the receipt reduced the fee balance by
(including both the cash portion and any existing advance that was drawn down).

## 3. Updated `void_fee_payment` and `delete_payment_voucher`

Both now also restore `advance_balance`:
- Add back `advance_applied` (the advance that was consumed by this receipt)
- Subtract `advance_credited` (the surplus that was credited to advance by this receipt)
The net change to `advance_balance` is `advance_applied - advance_credited`, which is
never allowed to go below zero.

## 4. Updated `generate_monthly_fee_vouchers`

After each challan is created or refreshed, the function calls `apply_advance_to_challan`
with the student's ID, the challan total, the challan ID, and the challan number. If the
student has an advance balance, it is automatically applied. The generation summary now
also reports `total_advance_applied`.

## Security
- All functions remain SECURITY DEFINER with `SET search_path = 'public'`.
- `apply_advance_to_challan` keeps its EXECUTE granted to `authenticated` only.
- No new tables, columns, or policies.
*/

-- 1. Rewrite apply_advance_to_challan to accept challan_id and insert a payment record
DROP FUNCTION IF EXISTS public.apply_advance_to_challan(uuid, numeric);

CREATE OR REPLACE FUNCTION public.apply_advance_to_challan(
  p_student_id uuid,
  p_amount numeric,
  p_challan_id uuid DEFAULT NULL,
  p_challan_number text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_advance numeric(10,2);
  v_applied numeric(10,2);
  v_challan_total numeric(12,2);
  v_paid numeric(12,2);
  v_status text;
  v_receipt text;
  v_payment_id uuid;
  v_balance numeric(10,2);
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF coalesce(p_amount, 0) <= 0 THEN
    RETURN jsonb_build_object('applied', 0, 'advance_balance', 0);
  END IF;

  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;

  v_advance := coalesce(v_student.advance_balance, 0);
  v_balance := coalesce(v_student.fee_balance, 0);

  -- Apply the advance up to the requested amount or the advance held, whichever is smaller.
  v_applied := least(v_advance, p_amount);

  IF v_applied <= 0 THEN
    RETURN jsonb_build_object('applied', 0, 'advance_balance', v_advance);
  END IF;

  v_advance := v_advance - v_applied;

  -- A receipt number for the advance deduction, so it is traceable in the ledger.
  v_receipt := 'ADV-' || to_char(CURRENT_DATE, 'YYMMDD') || '-'
    || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));

  -- Insert a payment record so the challan status and balance triggers handle fee_balance
  -- naturally. The source 'advance_deduction' distinguishes it from counter receipts.
  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    challan_id, challan_number, source, advance_applied, applied_amount
  ) VALUES (
    p_student_id, v_receipt, v_applied, 'cash', CURRENT_DATE,
    'Advance fee auto-deducted', greatest(0, v_balance - v_applied),
    p_challan_id, p_challan_number, 'advance_deduction', v_applied, v_applied
  )
  RETURNING id INTO v_payment_id;

  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (p_student_id, 'advance_deduction', v_applied, greatest(0, v_balance - v_applied));

  -- Reduce the advance balance. fee_balance is handled by the challan trigger below.
  UPDATE public.school_students SET advance_balance = v_advance WHERE id = p_student_id;

  -- Update the challan status so the balance trigger recalculates fee_balance correctly.
  IF p_challan_id IS NOT NULL THEN
    SELECT coalesce(total, 0) INTO v_challan_total FROM public.school_fee_challans WHERE id = p_challan_id;
    SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM public.school_fee_payments WHERE challan_id = p_challan_id AND voided = false;
    v_status := CASE
      WHEN v_paid >= v_challan_total THEN 'paid'
      WHEN v_paid > 0 THEN 'partial'
      ELSE 'unpaid'
    END;
    UPDATE public.school_fee_challans SET status = v_status WHERE id = p_challan_id;
  END IF;

  RETURN jsonb_build_object(
    'applied', v_applied,
    'advance_balance', v_advance,
    'payment_id', v_payment_id
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric, uuid, text) TO authenticated;

-- 2. Update record_fee_payment to set applied_amount correctly
DROP FUNCTION IF EXISTS public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric);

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
  v_advance numeric(10,2);
  v_advance_applied numeric(10,2) := 0;
  v_advance_credited numeric(10,2) := 0;
  v_new_advance numeric(10,2);
  v_cash_to_dues numeric(10,2);
  v_applied_total numeric(10,2);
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
  v_advance := coalesce(v_student.advance_balance, 0);
  v_due := greatest(coalesce(p_due_fee, v_balance), 0);
  v_payable := greatest(0, v_due + v_fine - v_concession - v_discount);

  -- Step 1: Apply existing advance balance to reduce the dues first.
  IF v_advance > 0 AND v_balance > 0 THEN
    v_advance_applied := least(v_advance, v_balance, v_payable);
    v_advance := v_advance - v_advance_applied;
    v_balance := greatest(0, v_balance - v_advance_applied);
  END IF;

  -- Step 2: Determine how much of the cash received goes to dues vs advance.
  v_cash_to_dues := least(v_amount, v_balance);
  v_advance_credited := greatest(0, v_amount - v_cash_to_dues);

  v_new_balance := greatest(0, v_balance - v_cash_to_dues);
  v_new_advance := v_advance + v_advance_credited;

  -- applied_amount is the total that reduced fee_balance: cash to dues + advance applied.
  v_applied_total := v_cash_to_dues + v_advance_applied;

  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee,
    advance_credited, advance_applied, applied_amount
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable,
    v_advance_credited, v_advance_applied, v_applied_total
  )
  RETURNING id INTO v_payment_id;

  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_student.id, 'payment', v_amount, v_new_balance);

  UPDATE public.school_students
    SET fee_balance = v_new_balance, advance_balance = v_new_advance
    WHERE id = v_student.id;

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
    'advance_balance', v_new_advance,
    'advance_applied', v_advance_applied,
    'advance_credited', v_advance_credited,
    'payment_date', v_payment_date,
    'method', v_method,
    'challan_number', v_challan.challan_number,
    'challan_status', v_status
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_fee_payment(uuid, numeric, text, date, text, text, text, text, numeric, numeric, numeric, numeric) TO authenticated;

-- 3. Update void_fee_payment to restore advance_balance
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
  v_advance numeric(10,2);
  v_restore numeric(10,2);
  v_new_balance numeric(10,2);
  v_advance_change numeric(10,2);
  v_new_advance numeric(10,2);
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

  SELECT coalesce(fee_balance, 0), coalesce(advance_balance, 0)
  INTO v_balance, v_advance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;

  -- Restore the fee balance by the amount this receipt actually reduced it.
  v_restore := greatest(coalesce(v_payment.applied_amount, v_payment.amount, 0), 0);
  v_new_balance := coalesce(v_balance, 0) + v_restore;

  -- Restore the advance balance: give back advance_applied, take back advance_credited.
  v_advance_change := coalesce(v_payment.advance_applied, 0) - coalesce(v_payment.advance_credited, 0);
  v_new_advance := greatest(0, coalesce(v_advance, 0) + v_advance_change);

  IF v_restore > 0 THEN
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_payment.student_id, 'reversal', v_restore, v_new_balance);

    UPDATE public.school_students
    SET fee_balance = v_new_balance, advance_balance = v_new_advance
    WHERE id = v_payment.student_id;
  ELSIF v_advance_change <> 0 THEN
    UPDATE public.school_students
    SET advance_balance = v_new_advance
    WHERE id = v_payment.student_id;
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
    'advance_balance', v_new_advance,
    'reason', v_reason
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_fee_payment(uuid, text) TO authenticated;

-- 4. Update delete_payment_voucher to restore advance_balance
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
  v_advance numeric(10,2);
  v_restore numeric(10,2);
  v_new_balance numeric(10,2);
  v_advance_change numeric(10,2);
  v_new_advance numeric(10,2);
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

  SELECT coalesce(fee_balance, 0), coalesce(advance_balance, 0)
  INTO v_balance, v_advance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;

  IF v_payment.voided THEN
    v_restore := 0;
  ELSE
    v_restore := greatest(coalesce(v_payment.applied_amount, v_payment.amount, 0), 0);
  END IF;
  v_new_balance := coalesce(v_balance, 0) + v_restore;

  v_advance_change := coalesce(v_payment.advance_applied, 0) - coalesce(v_payment.advance_credited, 0);
  v_new_advance := greatest(0, coalesce(v_advance, 0) + v_advance_change);

  IF v_restore > 0 THEN
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_payment.student_id, 'reversal', v_restore, v_new_balance);

    UPDATE public.school_students
    SET fee_balance = v_new_balance, advance_balance = v_new_advance
    WHERE id = v_payment.student_id;
  ELSIF v_advance_change <> 0 THEN
    UPDATE public.school_students
    SET advance_balance = v_new_advance
    WHERE id = v_payment.student_id;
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
    'advance_balance', v_new_advance,
    'reason', v_reason
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_payment_voucher(uuid, text) TO authenticated;

-- 5. Update generate_monthly_fee_vouchers to call apply_advance_to_challan after each challan
CREATE OR REPLACE FUNCTION public.generate_monthly_fee_vouchers(
  p_month text,
  p_due_date date DEFAULT NULL,
  p_class_name text DEFAULT NULL,
  p_section_name text DEFAULT NULL,
  p_include_fines boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_due date;
  v_due_day integer;
  v_actor uuid := auth.uid();
  v_rows jsonb;
  v_row jsonb;
  v_created integer := 0;
  v_updated integer := 0;
  v_skipped_paid integer := 0;
  v_skipped_structure integer := 0;
  v_billed numeric(12,2) := 0;
  v_arrears numeric(12,2) := 0;
  v_fines numeric(12,2) := 0;
  v_advance_applied_total numeric(12,2) := 0;
  v_challan_id uuid;
  v_advance_result jsonb;
  v_month_label text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;

  SELECT coalesce(s.due_day, 10) INTO v_due_day FROM public.school_fee_settings s WHERE s.id = 1;
  v_due_day := coalesce(v_due_day, 10);
  v_due := coalesce(p_due_date, (to_date(v_month || '-01', 'YYYY-MM-DD') + (v_due_day - 1) * INTERVAL '1 day')::date);

  v_rows := public.fee_monthly_voucher_preview(v_month, v_due, p_class_name, p_section_name);
  IF v_rows ? 'error' THEN
    RETURN v_rows;
  END IF;

  FOR v_row IN SELECT jsonb_array_elements(v_rows -> 'rows') LOOP
    IF coalesce((v_row ->> 'has_structure')::boolean, false) = false THEN
      v_skipped_structure := v_skipped_structure + 1;
      CONTINUE;
    END IF;

    IF coalesce(v_row ->> 'existing_status', '') = 'paid' THEN
      v_skipped_paid := v_skipped_paid + 1;
      CONTINUE;
    END IF;

    IF coalesce(v_row ->> 'existing', 'false')::boolean THEN
      v_challan_id := NULL;
      UPDATE public.school_fee_challans c
      SET
        student_name = v_row ->> 'student_name',
        class_name = v_row ->> 'class_name',
        section_name = v_row ->> 'section_name',
        due_date = v_due,
        tuition_fee = (v_row ->> 'tuition_fee')::numeric,
        admission_misc = (v_row ->> 'admission_misc')::numeric,
        exam_lab = (v_row ->> 'exam_lab')::numeric,
        transport = (v_row ->> 'transport')::numeric,
        arrears = (v_row ->> 'arrears')::numeric,
        concession = ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        late_fine = CASE WHEN coalesce(p_include_fines, true)
          THEN (v_row ->> 'late_fine')::numeric
          ELSE c.late_fine END,
        total = (v_row ->> 'total')::numeric
      WHERE c.student_id = (v_row ->> 'student_id')::uuid
        AND c.month = v_month
      RETURNING c.id INTO v_challan_id;
      v_updated := v_updated + 1;
    ELSE
      INSERT INTO public.school_fee_challans (
        student_id, student_name, class_name, section_name, month, due_date,
        tuition_fee, admission_misc, exam_lab, transport, arrears, concession, late_fine,
        total, status, created_by
      ) VALUES (
        (v_row ->> 'student_id')::uuid,
        v_row ->> 'student_name',
        v_row ->> 'class_name',
        v_row ->> 'section_name',
        v_month,
        v_due,
        (v_row ->> 'tuition_fee')::numeric,
        (v_row ->> 'admission_misc')::numeric,
        (v_row ->> 'exam_lab')::numeric,
        (v_row ->> 'transport')::numeric,
        (v_row ->> 'arrears')::numeric,
        ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        CASE WHEN coalesce(p_include_fines, true) THEN (v_row ->> 'late_fine')::numeric ELSE 0 END,
        (v_row ->> 'total')::numeric,
        'unpaid',
        v_actor
      )
      RETURNING id INTO v_challan_id;
      v_created := v_created + 1;
    END IF;

    v_billed := v_billed + (v_row ->> 'total')::numeric;
    v_arrears := v_arrears + (v_row ->> 'arrears')::numeric;
    v_fines := v_fines + (v_row ->> 'late_fine')::numeric;

    -- Auto-deduct advance balance against the new voucher.
    IF v_challan_id IS NOT NULL THEN
      v_advance_result := public.apply_advance_to_challan(
        (v_row ->> 'student_id')::uuid,
        (v_row ->> 'total')::numeric,
        v_challan_id,
        NULL
      );
      v_advance_applied_total := v_advance_applied_total + coalesce((v_advance_result ->> 'applied')::numeric, 0);
    END IF;
  END LOOP;

  v_month_label := trim(to_char(to_date(v_month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));

  PERFORM public.log_audit_event(
    'fee_monthly_vouchers_generated',
    'fees',
    'fee_challan_batch',
    NULL,
    'Monthly vouchers — ' || v_month_label,
    jsonb_build_object(
      'month', v_month,
      'due_date', v_due,
      'class_name', nullif(btrim(coalesce(p_class_name, '')), ''),
      'section_name', nullif(btrim(coalesce(p_section_name, '')), ''),
      'include_fines', coalesce(p_include_fines, true),
      'created', v_created,
      'refreshed', v_updated,
      'skipped_paid', v_skipped_paid,
      'skipped_no_structure', v_skipped_structure,
      'total_billed', v_billed,
      'total_arrears', v_arrears,
      'total_late_fines', v_fines,
      'total_advance_applied', v_advance_applied_total
    ),
    NULL
  );

  RETURN jsonb_build_object(
    'month', v_month,
    'due_date', v_due,
    'created', v_created,
    'refreshed', v_updated,
    'skipped_paid', v_skipped_paid,
    'skipped_no_structure', v_skipped_structure,
    'total_billed', v_billed,
    'total_arrears', v_arrears,
    'total_late_fines', v_fines,
    'total_advance_applied', v_advance_applied_total
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO service_role;
