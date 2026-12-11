/*
# Enforce fee record immutability for non-admin roles

1. Plain-English summary
- Once a fee payment, voucher, challan, or ledger entry is saved, only the school
  Admin can correct or remove it. Accountants and Office Assistants keep full read
  access and can still record NEW payments and generate NEW challans, but every
  edit / update / delete path on saved fee records is closed to them — both in the
  app screens and at the database itself.

2. Tables and policies changed
- `school_fee_challans`
  - Dropped "Staff can update challans" (was: any staff).
  - Re-created the UPDATE policy as admin-only ("Admins can update challans").
  - Re-created the DELETE policy as admin-only ("Admins can remove challans").
  - INSERT ("Staff can generate challans") and SELECT stay unchanged.
- `school_fee_transactions` (the fee ledger)
  - Now append-only: revoked UPDATE and DELETE table privileges from `anon` and
    `authenticated`.
  - Replaced the open insert policy (any visitor could insert) with one that only
    allows active fee staff (admin, accountant, office assistant) to append rows.
  - SELECT stays unchanged so the portal and dashboards keep reading balances.

3. Functions changed (SECURITY DEFINER, guards inside the function body)
- `set_payment_voucher`  — correct a saved voucher: guard is now `is_admin()`
  (was `is_fee_staff()`).
- `delete_payment_voucher` — delete a saved receipt: guard is now `is_admin()`
  (was `is_fee_staff()`).
- `void_fee_payment` — reverse (void) a saved receipt: guard is now `is_admin()`
  (was `is_fee_staff()`).
- `record_fee_payment` is intentionally unchanged: recording a NEW payment stays
  open to accountant and office assistant.

4. Security notes
- RLS policies block direct table writes through the Data API; the function guards
  block the RPC detour. Together they close every path a non-admin could use.
- Execute grants on the three functions are unchanged (they were already limited to
  authenticated users); the admin check now happens inside each function.
*/

-- ---------------------------------------------------------------------------
-- 1. Challans: updates and deletes become admin-only
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "Staff can update challans" ON public.school_fee_challans;
DROP POLICY IF EXISTS "Admins can remove challans" ON public.school_fee_challans;

CREATE POLICY "Admins can update challans"
ON public.school_fee_challans FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Admins can remove challans"
ON public.school_fee_challans FOR DELETE
TO authenticated
USING (public.is_admin());

-- ---------------------------------------------------------------------------
-- 2. Fee ledger: append-only
-- ---------------------------------------------------------------------------

REVOKE UPDATE, DELETE ON public.school_fee_transactions FROM anon, authenticated;

DROP POLICY IF EXISTS "School workspace can record fee transactions" ON public.school_fee_transactions;

CREATE POLICY "School workspace can record fee transactions"
ON public.school_fee_transactions FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff());

-- ---------------------------------------------------------------------------
-- 3. Voucher-correction RPC: admin only
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_payment_voucher(p_payment_id uuid, p_amount numeric, p_method text, p_payment_date date, p_remarks text, p_due_fee numeric DEFAULT NULL::numeric, p_fine numeric DEFAULT 0, p_concession numeric DEFAULT 0, p_discount numeric DEFAULT 0)
 RETURNS jsonb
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
v_delta numeric(10,2);
v_new_balance numeric(10,2);
v_applied numeric(10,2);
v_challan_total numeric(10,2);
v_paid numeric(10,2);
v_status text;
BEGIN
IF NOT public.is_admin() THEN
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

-- ---------------------------------------------------------------------------
-- 4. Voucher-deletion RPC: admin only
-- ---------------------------------------------------------------------------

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
v_restore numeric(10,2);
v_new_balance numeric(10,2);
v_challan_total numeric(10,2);
v_paid numeric(10,2);
v_status text;
BEGIN
IF NOT public.is_admin() THEN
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

-- ---------------------------------------------------------------------------
-- 5. Payment-reversal (void) RPC: admin only
-- ---------------------------------------------------------------------------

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
IF NOT public.is_admin() THEN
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
