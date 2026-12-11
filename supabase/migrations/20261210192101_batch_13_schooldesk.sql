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


CREATE TABLE IF NOT EXISTS admin_broadcast_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  body text NOT NULL,
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('normal', 'urgent')),
  target_roles text[] NOT NULL DEFAULT '{}',
  posted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  posted_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz,
  expires_at timestamptz
);
ALTER TABLE admin_broadcast_messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON admin_broadcast_messages TO authenticated;
GRANT INSERT, UPDATE, DELETE ON admin_broadcast_messages TO authenticated;
CREATE OR REPLACE FUNCTION is_current_user_admin()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM user_profiles
    WHERE id = auth.uid() AND role = 'admin' AND status = 'active'
  );
$$;
REVOKE EXECUTE ON FUNCTION is_current_user_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION is_current_user_admin() TO authenticated;
DROP POLICY IF EXISTS "broadcast_select_for_target" ON admin_broadcast_messages;
CREATE POLICY "broadcast_select_for_target"
ON admin_broadcast_messages FOR SELECT
TO authenticated
USING (
  deleted_at IS NULL
  AND (expires_at IS NULL OR expires_at > now())
  AND (
    is_current_user_admin()
    OR EXISTS (
      SELECT 1 FROM user_profiles up
      WHERE up.id = auth.uid()
        AND up.role = ANY (admin_broadcast_messages.target_roles)
    )
  )
);
DROP POLICY IF EXISTS "broadcast_insert_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_insert_admin"
ON admin_broadcast_messages FOR INSERT
TO authenticated
WITH CHECK (is_current_user_admin());
DROP POLICY IF EXISTS "broadcast_update_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_update_admin"
ON admin_broadcast_messages FOR UPDATE
TO authenticated
USING (is_current_user_admin())
WITH CHECK (is_current_user_admin());
DROP POLICY IF EXISTS "broadcast_delete_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_delete_admin"
ON admin_broadcast_messages FOR DELETE
TO authenticated
USING (is_current_user_admin());
CREATE INDEX IF NOT EXISTS idx_broadcast_active_created
ON admin_broadcast_messages (created_at DESC)
WHERE deleted_at IS NULL;


REVOKE INSERT, UPDATE, DELETE ON admin_broadcast_messages FROM anon;


CREATE TABLE IF NOT EXISTS principal_message (
  id text PRIMARY KEY DEFAULT 'default',
  greeting text NOT NULL DEFAULT 'Dear Students & Parents,',
  body text NOT NULL DEFAULT 'Welcome to our school. Education is the most powerful weapon which you can use to change the world. Let us work together to make this academic year a memorable and successful one for every student.',
  principal_name text NOT NULL DEFAULT 'Principal',
  designation text NOT NULL DEFAULT 'Principal',
  photo_url text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);
ALTER TABLE principal_message ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON principal_message TO authenticated;
GRANT INSERT, UPDATE ON principal_message TO authenticated;
DROP POLICY IF EXISTS "principal_message_select" ON principal_message;
CREATE POLICY "principal_message_select"
ON principal_message FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "principal_message_insert_admin" ON principal_message;
CREATE POLICY "principal_message_insert_admin"
ON principal_message FOR INSERT
TO authenticated
WITH CHECK (is_current_user_admin());
DROP POLICY IF EXISTS "principal_message_update_admin" ON principal_message;
CREATE POLICY "principal_message_update_admin"
ON principal_message FOR UPDATE
TO authenticated
USING (is_current_user_admin())
WITH CHECK (is_current_user_admin());
INSERT INTO principal_message (id)
VALUES ('default')
ON CONFLICT (id) DO NOTHING;


ALTER TABLE principal_message
  ADD COLUMN IF NOT EXISTS staff_greeting text NOT NULL DEFAULT 'Dear Colleagues,';
ALTER TABLE principal_message
  ADD COLUMN IF NOT EXISTS staff_body text NOT NULL DEFAULT 'Thank you for your dedication and hard work. Together, we shape the future of every student who walks through our doors. Let us continue to inspire, guide, and nurture with passion and integrity.';


CREATE TABLE IF NOT EXISTS public.parent_principal_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid REFERENCES public.school_students(id) ON DELETE SET NULL,
  sender_name text NOT NULL DEFAULT '',
  sender_user_id uuid DEFAULT auth.uid(),
  category text NOT NULL DEFAULT 'suggestion'
    CHECK (category IN ('suggestion', 'complaint', 'leave_request')),
  message_body text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'new'
    CHECK (status IN ('new', 'read', 'replied')),
  admin_reply text,
  replied_at timestamptz,
  replied_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS parent_principal_messages_created_idx
  ON public.parent_principal_messages (created_at DESC);
ALTER TABLE public.parent_principal_messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.parent_principal_messages TO authenticated;
DROP POLICY IF EXISTS "parent_msgs_select" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_select"
ON public.parent_principal_messages FOR SELECT
TO authenticated
USING (
  public.is_current_user_admin()
  OR sender_user_id = auth.uid()
);
DROP POLICY IF EXISTS "parent_msgs_insert" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_insert"
ON public.parent_principal_messages FOR INSERT
TO authenticated
WITH CHECK (true);
DROP POLICY IF EXISTS "parent_msgs_update" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_update"
ON public.parent_principal_messages FOR UPDATE
TO authenticated
USING (public.is_current_user_admin())
WITH CHECK (public.is_current_user_admin());
DROP POLICY IF EXISTS "parent_msgs_delete" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_delete"
ON public.parent_principal_messages FOR DELETE
TO authenticated
USING (public.is_current_user_admin());


CREATE TABLE IF NOT EXISTS public.school_booklist (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  subject_name text NOT NULL,
  book_title text NOT NULL,
  publisher text,
  edition text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_booklist_class_idx
  ON public.school_booklist (class_name);
ALTER TABLE public.school_booklist ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_booklist TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.school_booklist TO authenticated;
CREATE OR REPLACE FUNCTION public.can_manage_booklist()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant', 'accountant')
      AND status = 'active'
  );
$$;
REVOKE EXECUTE ON FUNCTION public.can_manage_booklist() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_booklist() TO authenticated;
DROP POLICY IF EXISTS "booklist_select" ON public.school_booklist;
CREATE POLICY "booklist_select"
ON public.school_booklist FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "booklist_insert" ON public.school_booklist;
CREATE POLICY "booklist_insert"
ON public.school_booklist FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_booklist());
DROP POLICY IF EXISTS "booklist_update" ON public.school_booklist;
CREATE POLICY "booklist_update"
ON public.school_booklist FOR UPDATE
TO authenticated
USING (public.can_manage_booklist())
WITH CHECK (public.can_manage_booklist());
DROP POLICY IF EXISTS "booklist_delete" ON public.school_booklist;
CREATE POLICY "booklist_delete"
ON public.school_booklist FOR DELETE
TO authenticated
USING (public.can_manage_booklist());


CREATE TABLE IF NOT EXISTS public.school_ptm_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL DEFAULT 'Parent-Teacher Meeting',
  ptm_date date NOT NULL DEFAULT CURRENT_DATE,
  start_time text,
  end_time text,
  target_classes text[],
  note text,
  status text NOT NULL DEFAULT 'scheduled'
    CHECK (status IN ('scheduled', 'completed', 'cancelled')),
  created_by uuid,
  created_by_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_ptm_sessions_date_idx
  ON public.school_ptm_sessions (ptm_date DESC);
ALTER TABLE public.school_ptm_sessions ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ptm_sessions TO authenticated;
CREATE OR REPLACE FUNCTION public.can_manage_ptm()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant')
      AND status = 'active'
  );
$$;
REVOKE EXECUTE ON FUNCTION public.can_manage_ptm() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_ptm() TO authenticated;
DROP POLICY IF EXISTS "ptm_sessions_select" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_select"
ON public.school_ptm_sessions FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "ptm_sessions_insert" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_insert"
ON public.school_ptm_sessions FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_ptm());
DROP POLICY IF EXISTS "ptm_sessions_update" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_update"
ON public.school_ptm_sessions FOR UPDATE
TO authenticated
USING (public.can_manage_ptm())
WITH CHECK (public.can_manage_ptm());
DROP POLICY IF EXISTS "ptm_sessions_delete" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_delete"
ON public.school_ptm_sessions FOR DELETE
TO authenticated
USING (public.can_manage_ptm());
CREATE TABLE IF NOT EXISTS public.school_ptm_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ptm_session_id uuid NOT NULL REFERENCES public.school_ptm_sessions(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  attendance_status text NOT NULL DEFAULT 'absent'
    CHECK (attendance_status IN ('attended', 'absent')),
  remarks text,
  marked_by uuid,
  marked_by_name text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (ptm_session_id, student_id)
);
CREATE INDEX IF NOT EXISTS school_ptm_attendance_session_idx
  ON public.school_ptm_attendance (ptm_session_id);
CREATE INDEX IF NOT EXISTS school_ptm_attendance_student_idx
  ON public.school_ptm_attendance (student_id);
ALTER TABLE public.school_ptm_attendance ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ptm_attendance TO authenticated;
CREATE OR REPLACE FUNCTION public.can_mark_ptm_attendance()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher')
      AND status = 'active'
  );
$$;
REVOKE EXECUTE ON FUNCTION public.can_mark_ptm_attendance() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_mark_ptm_attendance() TO authenticated;
DROP POLICY IF EXISTS "ptm_attendance_select" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_select"
ON public.school_ptm_attendance FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "ptm_attendance_insert" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_insert"
ON public.school_ptm_attendance FOR INSERT
TO authenticated
WITH CHECK (public.can_mark_ptm_attendance());
DROP POLICY IF EXISTS "ptm_attendance_update" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_update"
ON public.school_ptm_attendance FOR UPDATE
TO authenticated
USING (public.can_mark_ptm_attendance())
WITH CHECK (public.can_mark_ptm_attendance());
DROP POLICY IF EXISTS "ptm_attendance_delete" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_delete"
ON public.school_ptm_attendance FOR DELETE
TO authenticated
USING (public.is_current_user_admin());


CREATE TABLE IF NOT EXISTS public.school_syllabus_progress (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text,
  subject_name text NOT NULL,
  completion_percentage integer NOT NULL DEFAULT 0
    CHECK (completion_percentage >= 0 AND completion_percentage <= 100),
  current_topic text,
  updated_by uuid,
  updated_by_name text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_syllabus_progress_unique_idx
  ON public.school_syllabus_progress (class_name, COALESCE(section_name, ''), subject_name);
CREATE INDEX IF NOT EXISTS school_syllabus_progress_class_idx
  ON public.school_syllabus_progress (class_name, section_name);
ALTER TABLE public.school_syllabus_progress ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_syllabus_progress TO authenticated;
DROP POLICY IF EXISTS "syllabus_select" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_select"
ON public.school_syllabus_progress FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "syllabus_insert" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_insert"
ON public.school_syllabus_progress FOR INSERT
TO authenticated
WITH CHECK (true);
DROP POLICY IF EXISTS "syllabus_update" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_update"
ON public.school_syllabus_progress FOR UPDATE
TO authenticated
USING (true)
WITH CHECK (true);
DROP POLICY IF EXISTS "syllabus_delete" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_delete"
ON public.school_syllabus_progress FOR DELETE
TO authenticated
USING (public.is_current_user_admin());


CREATE TABLE IF NOT EXISTS school_sticky_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  content text NOT NULL,
  color text NOT NULL DEFAULT 'yellow' CHECK (color IN ('yellow', 'blue', 'pink', 'green')),
  alarm_at timestamptz,
  is_done boolean NOT NULL DEFAULT false,
  snoozed_until timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_sticky_notes ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS idx_sticky_notes_user_id ON school_sticky_notes (user_id);
GRANT SELECT, INSERT, UPDATE, DELETE ON school_sticky_notes TO authenticated;
DROP POLICY IF EXISTS "select_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "select_own_sticky_notes"
ON school_sticky_notes FOR SELECT
TO authenticated
USING (auth.uid() = user_id);
DROP POLICY IF EXISTS "insert_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "insert_own_sticky_notes"
ON school_sticky_notes FOR INSERT
TO authenticated
WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS "update_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "update_own_sticky_notes"
ON school_sticky_notes FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS "delete_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "delete_own_sticky_notes"
ON school_sticky_notes FOR DELETE
TO authenticated
USING (auth.uid() = user_id);


CREATE TABLE IF NOT EXISTS public.school_student_behavior (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  class_name text NOT NULL,
  section_name text NOT NULL DEFAULT '',
  entry_date date NOT NULL DEFAULT CURRENT_DATE,
  entry_type text NOT NULL DEFAULT 'minor_warning' CHECK (entry_type IN ('positive', 'minor_warning', 'serious_complaint')),
  category text NOT NULL DEFAULT 'behavior' CHECK (category IN ('discipline', 'uniform', 'homework', 'behavior')),
  description text NOT NULL DEFAULT '',
  show_on_portal boolean NOT NULL DEFAULT true,
  recorded_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  recorded_by_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_student_behavior_student_idx
  ON public.school_student_behavior (student_id);
CREATE INDEX IF NOT EXISTS school_student_behavior_class_idx
  ON public.school_student_behavior (class_name);
CREATE INDEX IF NOT EXISTS school_student_behavior_date_idx
  ON public.school_student_behavior (entry_date);
CREATE INDEX IF NOT EXISTS school_student_behavior_type_idx
  ON public.school_student_behavior (entry_type);
ALTER TABLE public.school_student_behavior ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_student_behavior TO authenticated;
CREATE OR REPLACE FUNCTION public.can_manage_behavior()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant', 'teacher')
      AND status = 'active'
  );
$$;
REVOKE EXECUTE ON FUNCTION public.can_manage_behavior() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_behavior() TO authenticated;
CREATE OR REPLACE FUNCTION public.portal_my_behavior(p_student_id uuid)
RETURNS TABLE (
  id uuid,
  student_name text,
  class_name text,
  section_name text,
  entry_date date,
  entry_type text,
  category text,
  description text,
  recorded_by_name text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT b.id, b.student_name, b.class_name, b.section_name, b.entry_date,
         b.entry_type, b.category, b.description, b.recorded_by_name
  FROM public.school_student_behavior b
  WHERE b.show_on_portal = true
    AND b.student_id = p_student_id
    AND EXISTS (
      SELECT 1 FROM public.parent_student_links spl
      WHERE spl.student_id = p_student_id
        AND spl.parent_user_id = auth.uid()
    );
$$;
REVOKE EXECUTE ON FUNCTION public.portal_my_behavior(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_my_behavior(uuid) TO authenticated;
DROP POLICY IF EXISTS "behavior_select" ON public.school_student_behavior;
CREATE POLICY "behavior_select"
ON public.school_student_behavior FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "behavior_insert" ON public.school_student_behavior;
CREATE POLICY "behavior_insert"
ON public.school_student_behavior FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_behavior());
DROP POLICY IF EXISTS "behavior_update" ON public.school_student_behavior;
CREATE POLICY "behavior_update"
ON public.school_student_behavior FOR UPDATE
TO authenticated
USING (public.can_manage_behavior())
WITH CHECK (public.can_manage_behavior());
DROP POLICY IF EXISTS "behavior_delete" ON public.school_student_behavior;
CREATE POLICY "behavior_delete"
ON public.school_student_behavior FOR DELETE
TO authenticated
USING (public.can_manage_behavior());


CREATE OR REPLACE FUNCTION public.admin_link_all_family_siblings()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_role text;
  v_count integer;
BEGIN
  SELECT (auth.jwt() ->> 'role') INTO v_role;
  IF v_role IS NULL THEN
    SELECT p.role INTO v_role
    FROM public.user_profiles p
    WHERE p.id = auth.uid();
  END IF;
  IF v_role <> 'admin' THEN
    RAISE EXCEPTION 'Only an administrator can run the family auto-link.';
  END IF;
  v_count := public.link_all_family_siblings();
  RETURN v_count;
END
$function$;
REVOKE EXECUTE ON FUNCTION public.link_all_family_siblings() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.link_family_siblings(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_link_all_family_siblings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_link_all_family_siblings() TO authenticated;
