/*
# Record who collected each fee on the student ledger

## What this does, in plain words

The Acknowledgment receipt already prints the name and the post of the person who
took the money at the counter. The student's own fee ledger — the running list of
payments and charges shown on the student's file — did not carry that information.
This migration adds it there as well, so the ledger reads exactly like the receipt:
"Received by Admin", "Received by Office Assistant", "Received by Accountant".

## 1. New columns

`public.school_fee_transactions` (the per-student fee ledger):
- `received_by_name` (text, nullable) — the full name of the person who collected the
  payment, captured at the moment the money was taken.
- `received_by_role` (text, nullable) — the post that person held at that moment
  (for example `admin`, `accountant`, `office_assistant`).

Both are nullable on purpose. A charge row, a reversal, an opening balance or any
ledger line that is not a counter receipt has no collector, and old rows written
before this migration keep their value as NULL.

## 2. Modified behaviour

- `public.record_fee_payment(...)` is re-created with identical money logic and
  validation. The only change is that the ledger row it writes now also stores
  `received_by_name` and `received_by_role`, taken from the same value the receipt
  row already uses. Both values are read inside the function from `auth.uid()`
  against `public.user_profiles`, never passed in by the browser, so a ledger line
  can never name someone who did not collect the money.

## 3. Backfill of history

Existing ledger rows are matched to their receipt by `student_id` and `created_at`.
The receipt and its ledger line are written by the same function inside the same
database transaction, so `now()` gives both rows an identical timestamp and the
match is exact. The backfill only touches rows whose collector is still NULL, so it
is safe to re-run and never overwrites a value already recorded.

## 4. Security

No policy, grant or RLS change. The two new columns are written only by the
SECURITY DEFINER function; no new table, view or function is exposed.

## Important notes

1. This migration is idempotent — every statement can be run again without effect.
2. It works on an empty database: the guarded column additions simply apply, and the
   backfill matches nothing.
3. No live row identifiers are copied into this file.
4. No top-level transaction control is used; the migration runner wraps it.
*/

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

-- Bring existing ledger lines up to date from the receipt they belong to.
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
