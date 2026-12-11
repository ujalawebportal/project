/*
# Fee reversal balance accuracy

1. Summary
   Reversing a receipt must put the student's balance back to exactly what it
   would have been if that receipt had never been recorded. The prior version
   added the full receipt amount back, which over-credited accounts that had
   already overpaid (balance clamped at zero).
2. What changes
   - Modified function: public.void_fee_payment(p_payment_id uuid, p_reason text).
     The amount put back is now least(receipt amount, current balance), so a
     reversal can only undo balance the receipt actually removed.
   - Ledger entry (school_fee_transactions, kind 'reversal') written only when
     money actually moved. The receipt itself still records the void via
     voided, voided_at, voided_by and void_reason.
   - Returned JSON reports restored and not_restored amounts.
3. Security
   - Unchanged: SECURITY DEFINER, fixed search_path, fee staff only (admin,
     accountant, office assistant), EXECUTE revoked from PUBLIC and anon,
     granted to authenticated. No tables/columns/policies/grants changed.
4. Notes
   - Receipts are never deleted. Idempotent (CREATE OR REPLACE only).
*/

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
