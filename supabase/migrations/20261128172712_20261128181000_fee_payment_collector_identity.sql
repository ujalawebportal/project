/*
# Fee receipts record who collected the money

## 1. Purpose

Every fee receipt and every ledger line should say who took the money, in the office's
own words — for example "Received by Admin", "Received by Office Assistant" or
"Received by Accountant". The person's role is captured alongside the name so a receipt
keeps saying what that person was at the time they collected the fee, even if their role
is changed later.

## 2. New columns on `school_fee_payments`

- `received_by_name` (text) — the full name of the user who recorded the collection.
- `received_by_role` (text) — that user's role at the moment of collection
  (`admin`, `accountant`, `office_assistant`, `teacher`, ...).

The table already carried `recorded_by` (a uuid of the collecting user). Nothing in the
app read it, so it never appeared on a receipt. These two text columns are what the
receipt and the ledger actually print.

## 3. Backfill

Existing receipts are filled in from `user_profiles` by matching `recorded_by` to the
user id, so history reads correctly too. The update only touches rows whose
`received_by_name` is still empty, so re-running this migration changes nothing.

## 4. Function change

`public.record_fee_payment(...)` is re-created with the same signature and the same
money logic as before. The only addition is that it looks up the caller in
`user_profiles` and stores their name and role on the receipt row it writes. If the
caller cannot be found, the name falls back to 'Staff' and the role to null, so a
receipt is never written without a name.

## 5. Security

No policy, grant or role check is changed. `record_fee_payment` remains SECURITY DEFINER,
still gated on `public.is_staff()`, and still the only path that writes a receipt.
Execute rights are left exactly as they were.

## 6. Notes

- Safe on an empty database: the column additions are guarded, and the backfill simply
  matches nothing.
- Idempotent: re-running adds no duplicate columns and re-creates the same function.
- No data is dropped or re-typed.
*/

-- 1. The two text columns the receipt and ledger print.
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

-- 2. Fill in receipts taken before these columns existed, from the recorded user.
UPDATE public.school_fee_payments p
SET received_by_name = coalesce(nullif(btrim(u.full_name), ''), nullif(btrim(u.username), ''), 'Staff'),
    received_by_role = u.role
FROM public.user_profiles u
WHERE u.id = p.recorded_by
  AND p.received_by_name IS NULL;

-- 3. Recording a payment now also stores who took it and what they were.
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
