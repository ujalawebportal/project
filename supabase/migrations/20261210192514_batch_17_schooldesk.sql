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


ALTER TABLE school_attendance
  DROP CONSTRAINT IF EXISTS school_attendance_status_check;
ALTER TABLE school_attendance
  ADD CONSTRAINT school_attendance_status_check
  CHECK (status = ANY (ARRAY['present'::text, 'absent'::text, 'late'::text, 'leave'::text, 'half_day'::text]));


ALTER TABLE school_half_day_leaves
  DROP CONSTRAINT IF EXISTS school_half_day_leaves_student_id_fkey;
ALTER TABLE school_half_day_leaves
  ADD CONSTRAINT school_half_day_leaves_student_id_fkey
  FOREIGN KEY (student_id) REFERENCES school_students(id) ON DELETE CASCADE;
NOTIFY pgrst, 'reload schema';


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'blood_group'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN blood_group text;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic text;
  END IF;
END $$;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic_file'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic_file text;
  END IF;
END $$;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'tc_slc_number'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN tc_slc_number text;
  END IF;
END $$;


CREATE OR REPLACE FUNCTION public.create_admission_notification(
  p_student_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_class text;
  v_title text := 'Admission confirmed';
  v_body text;
  v_id uuid;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student record no longer exists';
  END IF;
  v_class := coalesce(
    nullif(btrim(coalesce(v_student.admitted_in_class, '')), ''),
    nullif(btrim(coalesce(v_student.class_name, '')), ''),
    'their new class'
  );
  v_class := regexp_replace(v_class, '^class\s+', '', 'i');
  v_body := format(
    'Congratulations! Your child %s has been admitted to Class %s at The Ujala School.',
    v_student.full_name,
    v_class
  );
  SELECT id INTO v_id
  FROM public.school_portal_notifications
  WHERE student_id = p_student_id
    AND notification_type = 'admission'
  ORDER BY created_at DESC
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    UPDATE public.school_portal_notifications
    SET title = v_title,
        body = v_body,
        created_by = auth.uid(),
        created_at = now()
    WHERE id = v_id;
    RETURN v_id;
  END IF;
  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, created_by
  )
  VALUES (
    p_student_id, 'admission', v_title, v_body, NULL, auth.uid()
  )
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION public.create_admission_notification(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_admission_notification(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_ensure_parent_login(
  p_username text,
  p_password text,
  p_full_name text,
  p_student_id uuid,
  p_mobile text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
DECLARE
  v_clean text := lower(btrim(coalesce(p_username, '')));
  v_existing_id uuid;
  v_existing_role text;
  v_user_id uuid;
  v_created boolean := false;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;
  IF length(v_clean) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;
  IF p_student_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'That student record no longer exists';
  END IF;
  SELECT id, role INTO v_existing_id, v_existing_role
  FROM public.user_profiles
  WHERE lower(username) = v_clean
  LIMIT 1;
  IF v_existing_id IS NOT NULL THEN
    IF v_existing_role <> 'parent' THEN
      RAISE EXCEPTION 'Username already taken';
    END IF;
    v_user_id := v_existing_id;
  ELSE
    v_user_id := public.admin_provision_account(
      v_clean, p_password, p_full_name, 'parent', NULL, p_mobile
    );
    v_created := true;
  END IF;
  INSERT INTO public.parent_student_links (parent_user_id, student_id)
  VALUES (v_user_id, p_student_id)
  ON CONFLICT (parent_user_id, student_id) DO NOTHING;
  RETURN jsonb_build_object('created', v_created, 'user_id', v_user_id, 'username', v_clean);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) TO authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles' AND column_name = 'date_of_birth'
  ) THEN
    ALTER TABLE public.user_profiles ADD COLUMN date_of_birth date;
  END IF;
END $$;
GRANT SELECT (date_of_birth) ON public.user_profiles TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_birthday_wishes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  person_type text NOT NULL CHECK (person_type IN ('student', 'staff')),
  person_id uuid NOT NULL,
  person_name text NOT NULL,
  wish_date date NOT NULL,
  message text NOT NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_birthday_wishes_person_day_key UNIQUE (person_type, person_id, wish_date)
);
ALTER TABLE public.school_birthday_wishes ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_birthday_wishes TO authenticated;
DROP POLICY IF EXISTS "Staff can read birthday wishes" ON public.school_birthday_wishes;
CREATE POLICY "Staff can read birthday wishes"
ON public.school_birthday_wishes FOR SELECT
TO authenticated
USING (public.is_staff());
CREATE OR REPLACE FUNCTION public.birthday_list_for(p_date date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_me public.user_profiles%ROWTYPE;
  v_is_teacher boolean := false;
  v_classes text[];
  v_rows jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO v_me FROM public.user_profiles WHERE id = auth.uid();
  v_is_teacher := (v_me.role = 'teacher');
  IF v_is_teacher AND btrim(coalesce(v_me.full_name, '')) <> '' THEN
    SELECT array_agg(DISTINCT btrim(class_name)) INTO v_classes
    FROM public.school_sections
    WHERE lower(btrim(coalesce(class_teacher, ''))) = lower(btrim(v_me.full_name))
      AND btrim(coalesce(class_teacher, '')) <> ''
      AND btrim(coalesce(class_name, '')) <> '';
  END IF;
  SELECT coalesce(jsonb_agg(entry ORDER BY entry->>'sortName'), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT jsonb_build_object(
             'kind', 'student',
             'id', s.id,
             'name', s.full_name,
             'label', trim(both ' ' from concat_ws(' · ', nullif(btrim(coalesce(s.class_name, '')), ''), nullif(btrim(coalesce(s.section_name, '')), ''))),
             'phone', coalesce(
               nullif(btrim(coalesce(s.whatsapp_number, '')), ''),
               nullif(btrim(coalesce(s.messaging_number, '')), ''),
               nullif(btrim(coalesce(s.father_contact_number, '')), ''),
               nullif(btrim(coalesce(s.guardian_phone, '')), ''),
               nullif(btrim(coalesce(s.mother_number, '')), '')
             ),
             'sortName', s.full_name
           ) AS entry
    FROM public.school_students s
    WHERE s.status = 'active'
      AND s.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM s.date_of_birth) = EXTRACT(MONTH FROM p_date)
      AND EXTRACT(DAY FROM s.date_of_birth) = EXTRACT(DAY FROM p_date)
      AND (
        NOT v_is_teacher
        OR v_classes IS NULL
        OR cardinality(v_classes) = 0
        OR btrim(coalesce(s.class_name, '')) = ANY (v_classes)
      )
    UNION ALL
    SELECT jsonb_build_object(
             'kind', 'staff',
             'id', u.id,
             'name', u.full_name,
             'label', CASE u.role
                        WHEN 'admin' THEN 'Administrator'
                        WHEN 'teacher' THEN 'Teacher'
                        WHEN 'accountant' THEN 'Accountant'
                        WHEN 'office_assistant' THEN 'Office Assistant'
                        ELSE initcap(replace(u.role, '_', ' '))
                      END,
             'phone', nullif(btrim(coalesce(u.mobile_number, '')), ''),
             'sortName', u.full_name
           ) AS entry
    FROM public.user_profiles u
    WHERE u.status = 'active'
      AND u.role IN ('admin', 'teacher', 'accountant', 'office_assistant')
      AND u.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM u.date_of_birth) = EXTRACT(MONTH FROM p_date)
      AND EXTRACT(DAY FROM u.date_of_birth) = EXTRACT(DAY FROM p_date)
  ) listed;
  RETURN v_rows;
END $$;
REVOKE EXECUTE ON FUNCTION public.birthday_list_for(date) FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION public.run_daily_birthday_check(p_date date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_day date := coalesce(p_date, current_date);
  v_person record;
  v_message text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  FOR v_person IN
    SELECT DISTINCT s.id, s.full_name
    FROM public.school_students s
    WHERE s.status = 'active'
      AND s.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM s.date_of_birth) = EXTRACT(MONTH FROM v_day)
      AND EXTRACT(DAY FROM s.date_of_birth) = EXTRACT(DAY FROM v_day)
  LOOP
    v_message := format('Happy Birthday %s! Warmest birthday wishes from The Ujala School family.', v_person.full_name);
    INSERT INTO public.school_birthday_wishes (person_type, person_id, person_name, wish_date, message, created_by)
    VALUES ('student', v_person.id, v_person.full_name, v_day, v_message, auth.uid())
    ON CONFLICT (person_type, person_id, wish_date) DO NOTHING;
    INSERT INTO public.school_portal_notifications (student_id, notification_type, title, body, attendance_date, created_by)
    VALUES (v_person.id, 'birthday', 'Happy Birthday!', v_message, v_day, auth.uid())
    ON CONFLICT (student_id, notification_type, attendance_date) DO NOTHING;
  END LOOP;
  FOR v_person IN
    SELECT u.id, u.full_name
    FROM public.user_profiles u
    WHERE u.status = 'active'
      AND u.role IN ('admin', 'teacher', 'accountant', 'office_assistant')
      AND u.date_of_birth IS NOT NULL
      AND EXTRACT(MONTH FROM u.date_of_birth) = EXTRACT(MONTH FROM v_day)
      AND EXTRACT(DAY FROM u.date_of_birth) = EXTRACT(DAY FROM v_day)
  LOOP
    v_message := format('Happy Birthday %s! Warmest birthday wishes from The Ujala School family.', v_person.full_name);
    INSERT INTO public.school_birthday_wishes (person_type, person_id, person_name, wish_date, message, created_by)
    VALUES ('staff', v_person.id, v_person.full_name, v_day, v_message, auth.uid())
    ON CONFLICT (person_type, person_id, wish_date) DO NOTHING;
  END LOOP;
  RETURN public.birthday_list_for(v_day);
END $$;
REVOKE EXECUTE ON FUNCTION public.run_daily_birthday_check(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.run_daily_birthday_check(date) TO authenticated;
CREATE OR REPLACE FUNCTION public.fetch_todays_birthdays(p_date date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN public.birthday_list_for(coalesce(p_date, current_date));
END $$;
REVOKE EXECUTE ON FUNCTION public.fetch_todays_birthdays(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_todays_birthdays(date) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_set_staff_birthday(
  p_user_id uuid,
  p_date_of_birth date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_role text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change staff birthdays';
  END IF;
  SELECT role INTO v_role FROM public.user_profiles WHERE id = p_user_id;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;
  IF v_role IN ('parent', 'student') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;
  UPDATE public.user_profiles
  SET date_of_birth = p_date_of_birth
  WHERE id = p_user_id;
  RETURN jsonb_build_object('user_id', p_user_id, 'date_of_birth', p_date_of_birth);
END $$;
REVOKE EXECUTE ON FUNCTION public.admin_set_staff_birthday(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_staff_birthday(uuid, date) TO authenticated;