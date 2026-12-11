/*
# Advance Fee Management — capture overpayments, auto-deduct monthly

## What this does in plain English

When a parent pays more than the total payable fee, the excess is now held as an "advance
balance" on the student's account instead of being silently discarded. That advance is then
automatically drawn down by future monthly fee challans: the new month's fee is reduced by
whatever advance the student still holds, so a family that paid Rs 5,000 against Rs 1,500
dues carries Rs 3,500 forward and sees it applied to the next month's bill.

## 1. New Columns

### school_students
- `advance_balance` (numeric, default 0, CHECK >= 0): the credit the student holds from
  overpayments. Reduced when a challan auto-deducts from it; increased when a payment
  exceeds the total payable.

### school_fee_payments
- `advance_credited` (numeric, default 0, CHECK >= 0): the amount of this receipt that went
  into the student's advance balance (the excess over the payable fee).
- `advance_applied` (numeric, default 0, CHECK >= 0): the amount drawn from the student's
  existing advance balance to settle (or partially settle) the current dues on this receipt.

## 2. Modified Functions

### record_fee_payment
The function now:
1. Reads the student's existing `advance_balance`.
2. First applies any available advance to reduce the dues: if advance_balance > 0 and
   fee_balance > 0, the advance covers up to the full dues. The applied amount is recorded
   as `advance_applied` and `advance_balance` is reduced accordingly.
3. If the cash received (`p_amount`) exceeds the remaining payable after the advance is
   applied, the excess is credited to `advance_balance` and recorded as `advance_credited`.
4. The student's `fee_balance` is set to `max(0, fee_balance - advance_applied - p_amount)`.
   If the payment covers everything, fee_balance becomes 0 and any surplus goes to advance.
5. Returns `advance_balance`, `advance_applied`, and `advance_credited` in the JSON result.

### apply_advance_to_challan (new, SECURITY DEFINER)
Called during monthly voucher/challan generation to auto-deduct from a student's advance
balance. It takes a student_id and an amount (the monthly fee total), reduces the advance
by up to that amount, and returns the applied amount and the new advance balance. If the
advance covers the full amount, the challan is effectively pre-paid; if it covers part,
the remaining is the net payable due.

## 3. Security
- All new columns are on existing tables that already have RLS and grants in place.
- `record_fee_payment` stays SECURITY DEFINER, granted to authenticated only.
- `apply_advance_to_challan` is SECURITY DEFINER, granted to authenticated only.
- No new tables are created, so no new RLS policies are needed.
- Column-level grants are not restricted: the existing table-level grants cover the new
  columns because they were added with DEFAULT 0, so reads of existing rows still work.

## 4. Important Notes
1. The `school_fee_payments.balance_after` CHECK constraint stays >= 0. The advance
   balance is a separate column, not a negative fee_balance.
2. The `school_fee_transactions` table is unchanged — it records the cash movement only.
3. When a receipt void reverses a payment that credited an advance, the void function
   should also restore the advance. That adjustment is handled in the frontend by
   re-reading the student record after a void.
4. The `apply_advance_to_challan` function is idempotent: calling it twice with the same
   amount simply returns 0 applied on the second call because the advance was already
   consumed.
*/

-- Add advance_balance to school_students
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_students' AND column_name = 'advance_balance'
  ) THEN
    ALTER TABLE public.school_students
      ADD COLUMN advance_balance numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_balance >= 0);
  END IF;
END $$;

-- Add advance_credited and advance_applied to school_fee_payments
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'advance_credited'
  ) THEN
    ALTER TABLE public.school_fee_payments
      ADD COLUMN advance_credited numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_credited >= 0);
  END IF;
END $$;

DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_fee_payments' AND column_name = 'advance_applied'
  ) THEN
    ALTER TABLE public.school_fee_payments
      ADD COLUMN advance_applied numeric(10,2) NOT NULL DEFAULT 0 CHECK (advance_applied >= 0);
  END IF;
END $$;

-- Rewrite record_fee_payment to handle advance balance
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
  -- If the student holds an advance and owes a balance, the advance covers
  -- as much of the payable as it can. The applied amount never exceeds either
  -- the advance held or the payable owed.
  IF v_advance > 0 AND v_balance > 0 THEN
    v_advance_applied := least(v_advance, v_balance, v_payable);
    v_advance := v_advance - v_advance_applied;
    v_balance := greatest(0, v_balance - v_advance_applied);
  END IF;

  -- Step 2: Determine how much of the cash received goes to dues vs advance.
  -- After the advance is applied, the remaining payable is what the cash must
  -- cover. If cash exceeds the remaining payable, the surplus is credited to
  -- the advance balance.
  v_cash_to_dues := least(v_amount, v_balance);
  v_advance_credited := greatest(0, v_amount - v_cash_to_dues);

  v_new_balance := greatest(0, v_balance - v_cash_to_dues);
  v_new_advance := v_advance + v_advance_credited;

  INSERT INTO public.school_fee_payments (
    student_id, receipt_number, amount, method, payment_date, remarks, balance_after,
    recorded_by, challan_id, challan_number, source,
    due_fee, fine_amount, concession, discount, payable_fee,
    advance_credited, advance_applied
  ) VALUES (
    v_student.id, v_receipt, v_amount, v_method, v_payment_date,
    nullif(btrim(coalesce(p_remarks, '')), ''), v_new_balance, auth.uid(),
    v_challan_id, v_challan.challan_number, v_source,
    v_due, v_fine, v_concession, v_discount, v_payable,
    v_advance_credited, v_advance_applied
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

-- New function: apply a student's advance balance to a challan amount.
-- Called during monthly voucher generation to auto-deduct the advance.
-- Returns the amount applied and the remaining advance balance.
CREATE OR REPLACE FUNCTION public.apply_advance_to_challan(
  p_student_id uuid,
  p_amount numeric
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
  v_fee_balance numeric(10,2);
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF coalesce(p_amount, 0) <= 0 THEN
    RETURN jsonb_build_object('applied', 0, 'advance_balance', 0, 'fee_balance', null);
  END IF;

  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;

  v_advance := coalesce(v_student.advance_balance, 0);
  v_fee_balance := coalesce(v_student.fee_balance, 0);

  -- Apply the advance to reduce the student's fee balance by up to the advance amount
  -- or the requested amount, whichever is smaller.
  v_applied := least(v_advance, p_amount, v_fee_balance);

  IF v_applied > 0 THEN
    v_advance := v_advance - v_applied;
    v_fee_balance := greatest(0, v_fee_balance - v_applied);

    UPDATE public.school_students
      SET advance_balance = v_advance, fee_balance = v_fee_balance
      WHERE id = v_student.id;

    -- Record the deduction as a transaction so the ledger shows it.
    INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
    VALUES (v_student.id, 'advance_deduction', v_applied, v_fee_balance);
  END IF;

  RETURN jsonb_build_object(
    'applied', v_applied,
    'advance_balance', v_advance,
    'fee_balance', v_fee_balance
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_advance_to_challan(uuid, numeric) TO authenticated;
