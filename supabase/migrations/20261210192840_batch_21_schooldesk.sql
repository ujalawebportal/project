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
  IF v_payment.voided THEN
    v_restore := 0;
  ELSE
    v_restore := greatest(coalesce(v_payment.applied_amount, v_payment.amount, 0), 0);
  END IF;
  v_new_balance := coalesce(v_balance, 0) + v_restore;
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
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);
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
  -- 5. A bare admission number typed as digits only ("2401").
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


ALTER TABLE public.school_question_papers
  ADD COLUMN IF NOT EXISTS answer_key jsonb;
CREATE TABLE IF NOT EXISTS public.school_paper_check_results (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  paper_id uuid NOT NULL REFERENCES public.school_question_papers(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  exam_type_id uuid REFERENCES public.school_exam_types(id),
  subject_id uuid REFERENCES public.school_exam_subjects(id),
  class_name text NOT NULL DEFAULT '',
  check_ref text NOT NULL,
  mode text NOT NULL DEFAULT 'ai',
  total_score numeric(6,2) NOT NULL DEFAULT 0,
  total_max numeric(6,2) NOT NULL DEFAULT 0,
  results jsonb NOT NULL DEFAULT '[]'::jsonb,
  checked_by uuid DEFAULT auth.uid(),
  checked_by_name text NOT NULL DEFAULT '',
  checked_by_role text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_paper_check_results_mode_check
    CHECK (mode IN ('ai', 'offline')),
  CONSTRAINT school_paper_check_results_scores_check
    CHECK (total_score >= 0 AND total_max >= 0 AND total_score <= 1000 AND total_max <= 1000),
  CONSTRAINT school_paper_check_results_ref_key UNIQUE (check_ref)
);
CREATE INDEX IF NOT EXISTS school_paper_check_results_paper_idx
  ON public.school_paper_check_results (paper_id, created_at DESC);
CREATE INDEX IF NOT EXISTS school_paper_check_results_student_idx
  ON public.school_paper_check_results (student_id, created_at DESC);
ALTER TABLE public.school_paper_check_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_paper_check_results FROM anon, authenticated;
GRANT SELECT ON public.school_paper_check_results TO authenticated;
GRANT INSERT ON public.school_paper_check_results TO authenticated;
GRANT DELETE ON public.school_paper_check_results TO authenticated;
DROP POLICY IF EXISTS "Staff can read paper checks" ON public.school_paper_check_results;
CREATE POLICY "Staff can read paper checks"
ON public.school_paper_check_results FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Checking staff can save paper checks" ON public.school_paper_check_results;
CREATE POLICY "Checking staff can save paper checks"
ON public.school_paper_check_results FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher', 'office_assistant')
      AND status = 'active'
  )
);
DROP POLICY IF EXISTS "Checking staff can remove own paper checks" ON public.school_paper_check_results;
CREATE POLICY "Checking staff can remove own paper checks"
ON public.school_paper_check_results FOR DELETE
TO authenticated
USING (
  checked_by = auth.uid()
  AND EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher', 'office_assistant')
      AND status = 'active'
  )
);


CREATE OR REPLACE FUNCTION public.checkpaper_is_checker()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher', 'office_assistant')
      AND status = 'active'
  );
$function$;
CREATE OR REPLACE FUNCTION public.checkpaper_list_papers()
RETURNS TABLE (
  id uuid,
  title text,
  subject text,
  class_name text,
  time_allowed text,
  total_marks text,
  sections jsonb,
  answer_key jsonb,
  status text,
  created_by_name text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT p.id, p.title, p.subject, p.class_name, p.time_allowed, p.total_marks,
         p.sections, p.answer_key, p.status, p.created_by_name
  FROM public.school_question_papers p
  WHERE public.checkpaper_is_checker()
    AND (
      p.status <> 'sealed'
      OR EXISTS (
        SELECT 1 FROM public.user_profiles up
        WHERE up.id = auth.uid() AND up.role = 'admin'
      )
    )
  ORDER BY p.updated_at DESC;
$function$;
CREATE OR REPLACE FUNCTION public.papervault_update_answer_key(p_id uuid, p_answer_key jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
BEGIN
  IF NOT public.checkpaper_is_checker() THEN
    RAISE EXCEPTION 'not allowed';
  END IF;
  UPDATE public.school_question_papers
  SET answer_key = p_answer_key, updated_at = now()
  WHERE id = p_id
    AND created_by = auth.uid()
    AND status <> 'sealed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'paper not found, or you may not edit it';
  END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.checkpaper_save_exam_marks(
  p_exam_type_id uuid,
  p_subject_id uuid,
  p_student_id uuid,
  p_class_name text,
  p_obtained numeric,
  p_session_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  IF NOT public.checkpaper_is_checker() THEN
    RAISE EXCEPTION 'Paper checking marks can be saved by the administrator, a teacher or the office assistant only.';
  END IF;
  IF p_obtained IS NULL OR p_obtained < 0 THEN
    RAISE EXCEPTION 'Marks must be a number of zero or more.';
  END IF;
  SELECT s.max_marks INTO v_max
  FROM public.school_exam_subjects s
  WHERE s.id = p_subject_id AND s.exam_type_id = p_exam_type_id;
  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF p_obtained > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;
  INSERT INTO public.school_exam_marks
    (exam_type_id, student_id, subject_id, class_name, obtained_marks, is_absent, entered_by, session_id, updated_at)
  VALUES
    (p_exam_type_id, p_student_id, p_subject_id, p_class_name, p_obtained, false, auth.uid(), p_session_id, now())
  ON CONFLICT (student_id, subject_id) DO UPDATE
  SET obtained_marks = EXCLUDED.obtained_marks,
      is_absent = false,
      class_name = EXCLUDED.class_name,
      entered_by = EXCLUDED.entered_by,
      session_id = COALESCE(EXCLUDED.session_id, school_exam_marks.session_id),
      updated_at = now();
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.checkpaper_is_checker() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.checkpaper_list_papers() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.papervault_update_answer_key(uuid, jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.checkpaper_save_exam_marks(uuid, uuid, uuid, text, numeric, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.checkpaper_is_checker() TO authenticated;
GRANT EXECUTE ON FUNCTION public.checkpaper_list_papers() TO authenticated;
GRANT EXECUTE ON FUNCTION public.papervault_update_answer_key(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.checkpaper_save_exam_marks(uuid, uuid, uuid, text, numeric, uuid) TO authenticated;
