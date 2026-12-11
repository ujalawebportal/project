/*
# Make voucher correction (set_payment_voucher) advance-aware

## Purpose
When an existing receipt is corrected via "Update voucher", the advance fields
(`advance_credited`, `advance_balance`) must be recalculated and the student's
advance balance adjusted by the difference — the same way `record_fee_payment`
handles them on first save.

## Changes
1. `set_payment_voucher` — rewritten to:
   - Compute the old advance credited from the existing payment row.
   - Compute the new advance credited from the new amount vs the new payable.
   - Adjust the student's `advance_balance` by (new_advance_credited - old_advance_credited).
   - Update `advance_credited` on the payment row.
   - Return `advance_balance`, `advance_credited`, and `advance_applied` in the jsonb response.
2. No schema/column changes — all columns already exist from earlier advance fee migrations.
3. Security unchanged — the function was already SECURITY DEFINER with `is_fee_staff()` guard.
   `REVOKE`/`GRANT` re-applied to keep the execute privilege tight.

## Important notes
- The old `applied_amount` logic (cash that reduced fee_balance) is preserved.
- `fee_balance` is recalculated from the old balance + old cash-to-dues, then re-applied
  with the new cash-to-dues, so the delta is always correct even if due/fine/concession changed.
- `advance_applied` on an edited manual receipt is 0 (advance is only applied at first save
  or via `apply_advance_to_challan`); the function preserves it if it was non-zero.
*/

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
) RETURNS jsonb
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
  v_advance numeric(10,2);
  v_new_balance numeric(10,2);
  v_new_advance numeric(10,2);
  v_old_cash_to_dues numeric(10,2);
  v_new_cash_to_dues numeric(10,2);
  v_old_advance_credited numeric(10,2);
  v_new_advance_credited numeric(10,2);
  v_advance_delta numeric(10,2);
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

  -- Lock the student row and read current balances.
  SELECT coalesce(fee_balance, 0), coalesce(advance_balance, 0)
  INTO v_balance, v_advance
  FROM public.school_students WHERE id = v_payment.student_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;

  -- How much of the OLD receipt went to dues vs advance.
  v_old_cash_to_dues := least(coalesce(v_payment.amount, 0), coalesce(v_payment.payable_fee, 0));
  v_old_advance_credited := coalesce(v_payment.advance_credited, 0);

  -- How much of the NEW receipt goes to dues vs advance.
  v_new_cash_to_dues := least(v_amount, v_payable);
  v_new_advance_credited := greatest(0, v_amount - v_new_cash_to_dues);

  -- Recalculate fee_balance: reverse the old cash-to-dues, then apply the new.
  v_new_balance := greatest(0, v_balance + v_old_cash_to_dues - v_new_cash_to_dues);

  -- Adjust advance_balance by the change in advance credited.
  v_advance_delta := v_new_advance_credited - v_old_advance_credited;
  v_new_advance := greatest(0, v_advance + v_advance_delta);

  -- applied_amount is the cash that reduced fee_balance.
  v_applied := v_new_cash_to_dues + coalesce(v_payment.advance_applied, 0);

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
      advance_credited = v_new_advance_credited,
      applied_amount = v_applied,
      updated_at = now(),
      updated_by = auth.uid(),
      edit_count = coalesce(v_payment.edit_count, 0) + 1
  WHERE id = v_payment.id;

  -- Record the balance movement as a ledger entry.
  INSERT INTO public.school_fee_transactions (student_id, kind, amount, balance_after)
  VALUES (v_payment.student_id, 'payment', v_amount, v_new_balance);

  UPDATE public.school_students
  SET fee_balance = v_new_balance, advance_balance = v_new_advance
  WHERE id = v_payment.student_id;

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
    'advance_balance', v_new_advance,
    'advance_credited', v_new_advance_credited,
    'advance_applied', coalesce(v_payment.advance_applied, 0),
    'challan_status', v_status
  );
END $function$;

REVOKE EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_payment_voucher(uuid, numeric, text, date, text, numeric, numeric, numeric, numeric) TO authenticated;
