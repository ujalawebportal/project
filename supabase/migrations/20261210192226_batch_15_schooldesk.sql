CREATE TABLE IF NOT EXISTS public.school_teacher_diary (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_date date NOT NULL DEFAULT current_date,
  period_no integer NOT NULL CHECK (period_no BETWEEN 1 AND 8),
  class_name text NOT NULL,
  section_name text,
  subject text NOT NULL,
  entry_type text NOT NULL CHECK (entry_type IN ('classwork', 'homework', 'test')),
  lesson_description text NOT NULL DEFAULT '',
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_teacher_diary_date_idx
  ON public.school_teacher_diary (entry_date);
CREATE INDEX IF NOT EXISTS school_teacher_diary_created_idx
  ON public.school_teacher_diary (created_by, entry_date);
CREATE TABLE IF NOT EXISTS public.school_diary_copy_audits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  diary_id uuid NOT NULL REFERENCES public.school_teacher_diary (id) ON DELETE CASCADE,
  student_id uuid NOT NULL,
  student_name text NOT NULL DEFAULT '',
  copy_status text NOT NULL CHECK (copy_status IN ('matched', 'mismatch_incomplete')),
  remarks text NOT NULL DEFAULT '',
  outcome text NOT NULL CHECK (outcome IN ('praise', 'warning', 'fine')),
  stars integer CHECK (stars IS NULL OR stars BETWEEN 1 AND 5),
  fine_amount numeric(12,2) CHECK (fine_amount IS NULL OR fine_amount >= 0),
  fined boolean NOT NULL DEFAULT false,
  audited_by uuid NOT NULL DEFAULT auth.uid(),
  audited_by_name text NOT NULL DEFAULT '',
  audited_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_diary_copy_audits_diary_idx
  ON public.school_diary_copy_audits (diary_id);
CREATE TABLE IF NOT EXISTS public.school_diary_fines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles (id) ON DELETE CASCADE,
  staff_name text NOT NULL DEFAULT '',
  fine_date date NOT NULL DEFAULT current_date,
  amount numeric(12,2) NOT NULL CHECK (amount >= 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'applied', 'waived')),
  audit_id uuid,
  salary_payment_id uuid,
  applied_month date,
  applied_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_diary_fines_staff_idx
  ON public.school_diary_fines (staff_user_id, status, fine_date);
ALTER TABLE public.school_teacher_diary ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_diary_copy_audits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_diary_fines ENABLE ROW LEVEL SECURITY;
CREATE OR REPLACE FUNCTION public.can_manage_diary()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
SELECT EXISTS (
  SELECT 1 FROM public.user_profiles
  WHERE id = auth.uid() AND role IN ('admin', 'office_assistant') AND status = 'active'
);
$$;
GRANT EXECUTE ON FUNCTION public.can_manage_diary() TO authenticated;
REVOKE EXECUTE ON FUNCTION public.can_manage_diary() FROM PUBLIC, anon;
DROP POLICY IF EXISTS "diary_select_all_staff" ON public.school_teacher_diary;
CREATE POLICY "diary_select_all_staff" ON public.school_teacher_diary
FOR SELECT TO authenticated
USING (true);
DROP POLICY IF EXISTS "diary_insert_own" ON public.school_teacher_diary;
CREATE POLICY "diary_insert_own" ON public.school_teacher_diary
FOR INSERT TO authenticated
WITH CHECK (
  auth.uid() = created_by
  AND EXISTS (SELECT 1 FROM public.user_profiles WHERE id = auth.uid() AND status = 'active')
);
DROP POLICY IF EXISTS "audits_select_all_staff" ON public.school_diary_copy_audits;
CREATE POLICY "audits_select_all_staff" ON public.school_diary_copy_audits
FOR SELECT TO authenticated
USING (true);
DROP POLICY IF EXISTS "audits_insert_managers" ON public.school_diary_copy_audits;
CREATE POLICY "audits_insert_managers" ON public.school_diary_copy_audits
FOR INSERT TO authenticated
WITH CHECK (public.can_manage_diary());
DROP POLICY IF EXISTS "fines_select_all_staff" ON public.school_diary_fines;
CREATE POLICY "fines_select_all_staff" ON public.school_diary_fines
FOR SELECT TO authenticated
USING (true);
GRANT SELECT, INSERT ON public.school_teacher_diary TO authenticated;
GRANT SELECT, INSERT ON public.school_diary_copy_audits TO authenticated;
GRANT SELECT ON public.school_diary_fines TO authenticated;
CREATE OR REPLACE FUNCTION public.diary_audit_save(
  p_diary_id uuid,
  p_student_id uuid,
  p_student_name text,
  p_copy_status text,
  p_remarks text,
  p_outcome text,
  p_stars integer DEFAULT NULL,
  p_fine_amount numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_audit_id uuid;
  v_fined boolean;
  v_fine numeric;
  v_teacher uuid;
  v_entry_date date;
  v_existing uuid;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can verify copies';
  END IF;
  IF p_copy_status NOT IN ('matched', 'mismatch_incomplete') THEN
    RAISE EXCEPTION 'Choose a copy status';
  END IF;
  IF p_outcome NOT IN ('praise', 'warning', 'fine') THEN
    RAISE EXCEPTION 'Choose an outcome';
  END IF;
  SELECT created_by, entry_date INTO v_teacher, v_entry_date
  FROM public.school_teacher_diary WHERE id = p_diary_id;
  IF v_teacher IS NULL THEN
    RAISE EXCEPTION 'That diary entry could not be found';
  END IF;
  -- One verification per (diary entry, student): a re-check replaces the earlier row.
  SELECT id INTO v_existing FROM public.school_diary_copy_audits
  WHERE diary_id = p_diary_id AND student_id = p_student_id;
  v_fined := (p_outcome = 'fine' AND coalesce(p_fine_amount, 0) > 0);
  v_fine := CASE WHEN v_fined THEN round(greatest(p_fine_amount, 0), 2) ELSE NULL END;
  IF v_existing IS NOT NULL THEN
    UPDATE public.school_diary_copy_audits
    SET copy_status = p_copy_status, remarks = coalesce(p_remarks, ''), outcome = p_outcome,
        stars = CASE WHEN p_outcome = 'praise' THEN p_stars ELSE NULL END,
        fine_amount = CASE WHEN v_fined THEN v_fine ELSE NULL END,
        fined = v_fined,
        audited_by = auth.uid(),
        audited_by_name = coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), ''),
        audited_at = now()
    WHERE id = v_existing;
    v_audit_id := v_existing;
  ELSE
    INSERT INTO public.school_diary_copy_audits (
      diary_id, student_id, student_name, copy_status, remarks, outcome,
      stars, fine_amount, fined, audited_by, audited_by_name, audited_at
    )
    VALUES (
      p_diary_id, p_student_id, coalesce(p_student_name, ''), p_copy_status,
      coalesce(p_remarks, ''), p_outcome,
      CASE WHEN p_outcome = 'praise' THEN p_stars ELSE NULL END,
      CASE WHEN v_fined THEN v_fine ELSE NULL END,
      v_fined, auth.uid(),
      coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), ''),
      now()
    )
    RETURNING id INTO v_audit_id;
  END IF;
  -- The pending fine for this exact audit is replaced, never duplicated.
  IF v_existing IS NOT NULL THEN
    DELETE FROM public.school_diary_fines
    WHERE audit_id = v_existing AND status = 'pending';
  END IF;
  IF v_fined THEN
    INSERT INTO public.school_diary_fines (staff_user_id, staff_name, fine_date, amount, status, audit_id)
    VALUES (v_teacher,
            coalesce((SELECT full_name FROM public.user_profiles WHERE id = v_teacher), ''),
            v_entry_date, v_fine, 'pending', v_audit_id);
  END IF;
  RETURN jsonb_build_object('id', v_audit_id, 'fined', v_fined, 'fine_amount', v_fine);
END $$;
REVOKE EXECUTE ON FUNCTION public.diary_audit_save(uuid, uuid, text, text, text, text, integer, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.diary_audit_save(uuid, uuid, text, text, text, text, integer, numeric) TO authenticated;
ALTER TABLE public.school_staff_salary_payments
  ADD COLUMN IF NOT EXISTS diary_fine_deduction numeric(12,2) NOT NULL DEFAULT 0;
CREATE OR REPLACE FUNCTION public.staff_payroll_month(p_month date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
v_start date := date_trunc('month', p_month)::date;
v_end date := (date_trunc('month', p_month) + interval '1 month')::date;
v_rows jsonb;
BEGIN
IF NOT is_admin() THEN
RETURN jsonb_build_object('error', 'not_authorized');
END IF;
SELECT coalesce(jsonb_agg(entry ORDER BY entry->>'staff_name'), '[]'::jsonb)
INTO v_rows
FROM (
SELECT jsonb_build_object(
'staff_user_id', u.id,
'staff_name', u.full_name,
'staff_role', u.role,
'has_package', (pkg.id IS NOT NULL),
'attendance_present', coalesce(att.present_days, 0),
'attendance_absent', coalesce(att.absent_days, 0),
'attendance_late', coalesce(att.late_days, 0),
'attendance_leave', coalesce(att.leave_days, 0),
'unpaid_leave_days', coalesce(unpaid.days, 0),
'already_paid', (pay.staff_user_id IS NOT NULL),
'paid_on', pay.paid_on,
'advance_outstanding', coalesce(adv.outstanding, 0),
'suggested_advance', coalesce(adv.installment, 0),
'diary_fine', coalesce(fin.total, 0)
) AS entry
FROM user_profiles u
LEFT JOIN school_staff_pay_packages pkg
ON pkg.staff_user_id = u.id
LEFT JOIN (
SELECT a.staff_user_id,
count(*) FILTER (WHERE a.status = 'present') AS present_days,
count(*) FILTER (WHERE a.status = 'absent')  AS absent_days,
count(*) FILTER (WHERE a.status = 'late')    AS late_days,
count(*) FILTER (WHERE a.status = 'leave')   AS leave_days
FROM school_staff_attendance a
WHERE a.attendance_date >= v_start AND a.attendance_date < v_end
GROUP BY a.staff_user_id
) att ON att.staff_user_id = u.id
LEFT JOIN (
SELECT l.staff_user_id, count(*) AS days
FROM school_staff_leave_requests l
WHERE l.leave_type = 'unpaid'
AND l.status = 'approved'
AND l.start_date < v_end
AND l.end_date >= v_start
GROUP BY l.staff_user_id
) unpaid ON unpaid.staff_user_id = u.id
LEFT JOIN (
SELECT sp.staff_user_id, min(sp.paid_on) AS paid_on
FROM school_staff_salary_payments sp
WHERE sp.period_month >= v_start AND sp.period_month < v_end
GROUP BY sp.staff_user_id
) pay ON pay.staff_user_id = u.id
LEFT JOIN LATERAL (
SELECT round(sum(greatest(ad.amount - coalesce(rec.recovered, 0), 0)), 2) AS outstanding,
min(ad.monthly_installment) AS installment
FROM school_staff_advances ad
LEFT JOIN (
SELECT sp2.advance_id, sum(sp2.advance_deduction) AS recovered
FROM school_staff_salary_payments sp2
WHERE sp2.advance_id IS NOT NULL
GROUP BY sp2.advance_id
) rec ON rec.advance_id = ad.id
WHERE ad.staff_user_id = u.id
AND ad.status = 'active'
) adv ON true
LEFT JOIN LATERAL (
SELECT sum(f.amount) AS total
FROM school_diary_fines f
WHERE f.staff_user_id = u.id
AND f.status = 'pending'
AND f.fine_date >= v_start
AND f.fine_date < v_end
) fin ON true
WHERE u.status = 'active'
AND u.role IN ('admin', 'teacher', 'office_assistant', 'accountant', 'support_staff')
) rows_src;
RETURN jsonb_build_object(
'ok', true,
'month', v_start,
'rows', v_rows
);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.staff_payroll_month(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_payroll_month(date) TO authenticated;
CREATE OR REPLACE FUNCTION public.admin_pay_staff_salary(
  p_staff_user_id uuid,
  p_period_month date DEFAULT NULL,
  p_absent_days integer DEFAULT NULL,
  p_late_days integer DEFAULT NULL,
  p_advance_deduction numeric DEFAULT NULL,
  p_other_deduction numeric DEFAULT 0,
  p_payment_method text DEFAULT 'cash',
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
v_package public.school_staff_pay_packages%ROWTYPE;
v_staff public.user_profiles%ROWTYPE;
v_month date;
v_absent integer;
v_late integer;
v_allowances numeric;
v_gross numeric;
v_absent_deduction numeric;
v_late_deduction numeric;
v_pf numeric;
v_advance numeric := 0;
v_other numeric;
v_diary_fine numeric := 0;
v_total numeric;
v_net numeric;
v_advance_row public.school_staff_advances%ROWTYPE;
v_outstanding numeric;
v_advance_id uuid;
v_payment_id uuid;
v_paid_on date := current_date;
BEGIN
IF NOT public.can_manage_users() THEN
RAISE EXCEPTION 'Only administrators can pay salaries';
END IF;
v_month := date_trunc('month', coalesce(p_period_month, current_date))::date;
SELECT * INTO v_staff FROM public.user_profiles WHERE id = p_staff_user_id;
IF NOT FOUND THEN
RAISE EXCEPTION 'That staff member could not be found';
END IF;
SELECT * INTO v_package FROM public.school_staff_pay_packages WHERE staff_user_id = p_staff_user_id;
IF NOT FOUND THEN
RAISE EXCEPTION 'Set up a pay package for this staff member first';
END IF;
IF EXISTS (
SELECT 1 FROM public.school_staff_salary_payments
WHERE staff_user_id = p_staff_user_id AND period_month = v_month
) THEN
RAISE EXCEPTION 'Salary for this month has already been paid';
END IF;
-- Diary audit fines: every pending fine dated inside the paid month is deducted here
-- and marked applied, so it appears on the slip exactly once.
SELECT coalesce(sum(f.amount), 0) INTO v_diary_fine
FROM public.school_diary_fines f
WHERE f.staff_user_id = p_staff_user_id
AND f.status = 'pending'
AND f.fine_date >= v_month
AND f.fine_date < v_month + interval '1 month';
v_diary_fine := round(v_diary_fine, 2);
IF p_absent_days IS NULL THEN
SELECT count(*) INTO v_absent
FROM public.school_staff_attendance
WHERE staff_user_id = p_staff_user_id AND status = 'absent'
AND attendance_date >= v_month AND attendance_date < v_month + interval '1 month';
ELSE
v_absent := greatest(coalesce(p_absent_days, 0), 0);
END IF;
IF p_late_days IS NULL THEN
SELECT count(*) INTO v_late
FROM public.school_staff_attendance
WHERE staff_user_id = p_staff_user_id AND status = 'late'
AND attendance_date >= v_month AND attendance_date < v_month + interval '1 month';
ELSE
v_late := greatest(coalesce(p_late_days, 0), 0);
END IF;
v_allowances := v_package.house_rent_allowance + v_package.conveyance_allowance
+ v_package.medical_allowance + v_package.medical_allowance;
v_gross := v_package.basic_salary + v_allowances;
v_absent_deduction := round(v_absent * v_package.absent_deduction_rate, 2);
v_late_deduction := round(v_late * v_package.late_deduction_rate, 2);
v_pf := round(v_package.basic_salary * v_package.pf_percentage / 100, 2);
IF coalesce(p_advance_deduction, 0) > 0 THEN
SELECT * INTO v_advance_row
FROM public.school_staff_advances
WHERE staff_user_id = p_staff_user_id AND status = 'active'
ORDER BY advance_date, created_at
LIMIT 1;
IF FOUND THEN
SELECT v_advance_row.amount - coalesce((
SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
WHERE p.advance_id = v_advance_row.id
), 0) INTO v_outstanding;
v_advance := least(greatest(coalesce(p_advance_deduction, 0), 0), greatest(v_outstanding, 0));
IF v_advance > 0 THEN
v_advance_id := v_advance_row.id;
ELSE
v_advance := 0;
END IF;
END IF;
END IF;
v_other := greatest(coalesce(p_other_deduction, 0), 0);
v_total := v_absent_deduction + v_late_deduction + v_advance + v_pf + v_other + v_diary_fine;
v_net := greatest(v_gross - v_total, 0);
INSERT INTO public.school_staff_salary_payments (
staff_user_id, period_month, staff_name, staff_role, basic_salary,
house_rent_allowance, conveyance_allowance, medical_allowance, other_allowance,
gross_salary, absent_days, late_days, absent_deduction, late_deduction,
advance_deduction, pf_deduction, other_deduction, diary_fine_deduction,
total_deductions, net_salary, advance_id, payment_method, paid_on, note, paid_by
)
VALUES (
p_staff_user_id, v_month, v_staff.full_name, v_staff.role, v_package.basic_salary,
v_package.house_rent_allowance, v_package.conveyance_allowance,
v_package.medical_allowance, v_package.other_allowance,
v_gross, v_absent, v_late, v_absent_deduction, v_late_deduction,
v_advance, v_pf, v_other, v_diary_fine, v_total, v_net,
v_advance_id, coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
v_paid_on, nullif(btrim(coalesce(p_note, '')), ''), auth.uid()
)
RETURNING id INTO v_payment_id;
IF v_pf > 0 THEN
INSERT INTO public.school_staff_pf_contributions (
staff_user_id, period_month, basic_salary, employee_contribution,
school_contribution, payment_id
)
VALUES (p_staff_user_id, v_month, v_package.basic_salary, v_pf, v_pf, v_payment_id)
ON CONFLICT (staff_user_id, period_month) DO NOTHING;
END IF;
IF v_advance_id IS NOT NULL THEN
SELECT v_advance_row.amount - coalesce((
SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
WHERE p.advance_id = v_advance_id
), 0) INTO v_outstanding;
IF v_outstanding <= 0 THEN
UPDATE public.school_staff_advances
SET status = 'closed', closed_on = v_paid_on
WHERE id = v_advance_id;
END IF;
END IF;
IF v_diary_fine > 0 THEN
UPDATE public.school_diary_fines
SET status = 'applied', applied_month = v_month,
applied_at = now(), salary_payment_id = v_payment_id
WHERE staff_user_id = p_staff_user_id
AND status = 'pending'
AND fine_date >= v_month
AND fine_date < v_month + interval '1 month';
END IF;
RETURN jsonb_build_object(
'id', v_payment_id,
'staff_user_id', p_staff_user_id,
'staff_name', v_staff.full_name,
'staff_role', v_staff.role,
'period_month', v_month,
'basic_salary', v_package.basic_salary,
'house_rent_allowance', v_package.house_rent_allowance,
'conveyance_allowance', v_package.conveyance_allowance,
'medical_allowance', v_package.medical_allowance,
'other_allowance', v_package.other_allowance,
'gross_salary', v_gross,
'absent_days', v_absent,
'late_days', v_late,
'absent_deduction', v_absent_deduction,
'late_deduction', v_late_deduction,
'advance_deduction', v_advance,
'pf_deduction', v_pf,
'other_deduction', v_other,
'diary_fine_deduction', v_diary_fine,
'total_deductions', v_total,
'net_salary', v_net,
'payment_method', coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
'paid_on', v_paid_on
);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) TO authenticated;


CREATE OR REPLACE FUNCTION public.admin_pay_staff_salary(
  p_staff_user_id uuid,
  p_period_month date DEFAULT NULL,
  p_absent_days integer DEFAULT NULL,
  p_late_days integer DEFAULT NULL,
  p_advance_deduction numeric DEFAULT NULL,
  p_other_deduction numeric DEFAULT 0,
  p_payment_method text DEFAULT 'cash',
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
v_package public.school_staff_pay_packages%ROWTYPE;
v_staff public.user_profiles%ROWTYPE;
v_month date;
v_absent integer;
v_late integer;
v_allowances numeric;
v_gross numeric;
v_absent_deduction numeric;
v_late_deduction numeric;
v_pf numeric;
v_advance numeric := 0;
v_other numeric;
v_diary_fine numeric := 0;
v_total numeric;
v_net numeric;
v_advance_row public.school_staff_advances%ROWTYPE;
v_outstanding numeric;
v_advance_id uuid;
v_payment_id uuid;
v_paid_on date := current_date;
BEGIN
IF NOT public.can_manage_users() THEN
RAISE EXCEPTION 'Only administrators can pay salaries';
END IF;
v_month := date_trunc('month', coalesce(p_period_month, current_date))::date;
SELECT * INTO v_staff FROM public.user_profiles WHERE id = p_staff_user_id;
IF NOT FOUND THEN
RAISE EXCEPTION 'That staff member could not be found';
END IF;
SELECT * INTO v_package FROM public.school_staff_pay_packages WHERE staff_user_id = p_staff_user_id;
IF NOT FOUND THEN
RAISE EXCEPTION 'Set up a pay package for this staff member first';
END IF;
IF EXISTS (
SELECT 1 FROM public.school_staff_salary_payments
WHERE staff_user_id = p_staff_user_id AND period_month = v_month
) THEN
RAISE EXCEPTION 'Salary for this month has already been paid';
END IF;
-- Diary audit fines: every pending fine dated inside the paid month is deducted here
-- and marked applied, so it appears on the slip exactly once.
SELECT coalesce(sum(f.amount), 0) INTO v_diary_fine
FROM public.school_diary_fines f
WHERE f.staff_user_id = p_staff_user_id
AND f.status = 'pending'
AND f.fine_date >= v_month
AND f.fine_date < v_month + interval '1 month';
v_diary_fine := round(v_diary_fine, 2);
IF p_absent_days IS NULL THEN
SELECT count(*) INTO v_absent
FROM public.school_staff_attendance
WHERE staff_user_id = p_staff_user_id AND status = 'absent'
AND attendance_date >= v_month AND attendance_date < v_month + interval '1 month';
ELSE
v_absent := greatest(coalesce(p_absent_days, 0), 0);
END IF;
IF p_late_days IS NULL THEN
SELECT count(*) INTO v_late
FROM public.school_staff_attendance
WHERE staff_user_id = p_staff_user_id AND status = 'late'
AND attendance_date >= v_month AND attendance_date < v_month + interval '1 month';
ELSE
v_late := greatest(coalesce(p_late_days, 0), 0);
END IF;
v_allowances := v_package.house_rent_allowance + v_package.conveyance_allowance
+ v_package.medical_allowance + v_package.other_allowance;
v_gross := v_package.basic_salary + v_allowances;
v_absent_deduction := round(v_absent * v_package.absent_deduction_rate, 2);
v_late_deduction := round(v_late * v_package.late_deduction_rate, 2);
v_pf := round(v_package.basic_salary * v_package.pf_percentage / 100, 2);
IF coalesce(p_advance_deduction, 0) > 0 THEN
SELECT * INTO v_advance_row
FROM public.school_staff_advances
WHERE staff_user_id = p_staff_user_id AND status = 'active'
ORDER BY advance_date, created_at
LIMIT 1;
IF FOUND THEN
SELECT v_advance_row.amount - coalesce((
SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
WHERE p.advance_id = v_advance_row.id
), 0) INTO v_outstanding;
v_advance := least(greatest(coalesce(p_advance_deduction, 0), 0), greatest(v_outstanding, 0));
IF v_advance > 0 THEN
v_advance_id := v_advance_row.id;
ELSE
v_advance := 0;
END IF;
END IF;
END IF;
v_other := greatest(coalesce(p_other_deduction, 0), 0);
v_total := v_absent_deduction + v_late_deduction + v_advance + v_pf + v_other + v_diary_fine;
v_net := greatest(v_gross - v_total, 0);
INSERT INTO public.school_staff_salary_payments (
staff_user_id, period_month, staff_name, staff_role, basic_salary,
house_rent_allowance, conveyance_allowance, medical_allowance, other_allowance,
gross_salary, absent_days, late_days, absent_deduction, late_deduction,
advance_deduction, pf_deduction, other_deduction, diary_fine_deduction,
total_deductions, net_salary, advance_id, payment_method, paid_on, note, paid_by
)
VALUES (
p_staff_user_id, v_month, v_staff.full_name, v_staff.role, v_package.basic_salary,
v_package.house_rent_allowance, v_package.conveyance_allowance,
v_package.medical_allowance, v_package.other_allowance,
v_gross, v_absent, v_late, v_absent_deduction, v_late_deduction,
v_advance, v_pf, v_other, v_diary_fine, v_total, v_net,
v_advance_id, coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
v_paid_on, nullif(btrim(coalesce(p_note, '')), ''), auth.uid()
)
RETURNING id INTO v_payment_id;
IF v_pf > 0 THEN
INSERT INTO public.school_staff_pf_contributions (
staff_user_id, period_month, basic_salary, employee_contribution,
school_contribution, payment_id
)
VALUES (p_staff_user_id, v_month, v_package.basic_salary, v_pf, v_pf, v_payment_id)
ON CONFLICT (staff_user_id, period_month) DO NOTHING;
END IF;
IF v_advance_id IS NOT NULL THEN
SELECT v_advance_row.amount - coalesce((
SELECT sum(p.advance_deduction) FROM public.school_staff_salary_payments p
WHERE p.advance_id = v_advance_id
), 0) INTO v_outstanding;
IF v_outstanding <= 0 THEN
UPDATE public.school_staff_advances
SET status = 'closed', closed_on = v_paid_on
WHERE id = v_advance_id;
END IF;
END IF;
IF v_diary_fine > 0 THEN
UPDATE public.school_diary_fines
SET status = 'applied', applied_month = v_month,
applied_at = now(), salary_payment_id = v_payment_id
WHERE staff_user_id = p_staff_user_id
AND status = 'pending'
AND fine_date >= v_month
AND fine_date < v_month + interval '1 month';
END IF;
RETURN jsonb_build_object(
'id', v_payment_id,
'staff_user_id', p_staff_user_id,
'staff_name', v_staff.full_name,
'staff_role', v_staff.role,
'period_month', v_month,
'basic_salary', v_package.basic_salary,
'house_rent_allowance', v_package.house_rent_allowance,
'conveyance_allowance', v_package.conveyance_allowance,
'medical_allowance', v_package.medical_allowance,
'other_allowance', v_package.other_allowance,
'gross_salary', v_gross,
'absent_days', v_absent,
'late_days', v_late,
'absent_deduction', v_absent_deduction,
'late_deduction', v_late_deduction,
'advance_deduction', v_advance,
'pf_deduction', v_pf,
'other_deduction', v_other,
'diary_fine_deduction', v_diary_fine,
'total_deductions', v_total,
'net_salary', v_net,
'payment_method', coalesce(nullif(btrim(coalesce(p_payment_method, '')), ''), 'cash'),
'paid_on', v_paid_on
);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_pay_staff_salary(uuid, date, integer, integer, numeric, numeric, text, text) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_copy_inspections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inspection_date date NOT NULL DEFAULT current_date,
  class_name text NOT NULL,
  section_name text,
  subject text NOT NULL,
  teacher_id uuid REFERENCES public.user_profiles (id) ON DELETE SET NULL,
  teacher_name text NOT NULL DEFAULT '',
  students_checked text NOT NULL DEFAULT '',
  students_notified integer NOT NULL DEFAULT 0,
  check_regular_sign boolean NOT NULL DEFAULT false,
  check_mistakes_corrected boolean NOT NULL DEFAULT false,
  check_index_dates boolean NOT NULL DEFAULT false,
  check_neatness boolean NOT NULL DEFAULT false,
  outcome text NOT NULL CHECK (outcome IN ('praise', 'warning', 'fine')),
  stars integer CHECK (stars IS NULL OR stars BETWEEN 1 AND 5),
  fine_amount numeric(12,2) CHECK (fine_amount IS NULL OR fine_amount >= 0),
  fined boolean NOT NULL DEFAULT false,
  notify_parent boolean NOT NULL DEFAULT false,
  remarks text NOT NULL DEFAULT '',
  inspected_by uuid NOT NULL DEFAULT auth.uid(),
  inspected_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_copy_inspections_date_idx
  ON public.school_copy_inspections (inspection_date);
CREATE INDEX IF NOT EXISTS school_copy_inspections_teacher_idx
  ON public.school_copy_inspections (teacher_id);
ALTER TABLE public.school_copy_inspections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_diary_fines
  ADD COLUMN IF NOT EXISTS inspection_id uuid;
DROP POLICY IF EXISTS "inspections_select_all_staff" ON public.school_copy_inspections;
CREATE POLICY "inspections_select_all_staff" ON public.school_copy_inspections
FOR SELECT TO authenticated
USING (true);
DROP POLICY IF EXISTS "inspections_insert_managers" ON public.school_copy_inspections;
CREATE POLICY "inspections_insert_managers" ON public.school_copy_inspections
FOR INSERT TO authenticated
WITH CHECK (public.can_manage_diary());
GRANT SELECT, INSERT ON public.school_copy_inspections TO authenticated;
CREATE OR REPLACE FUNCTION public.copy_inspection_save(
  p_inspection_date date,
  p_class_name text,
  p_section_name text,
  p_subject text,
  p_teacher_id uuid,
  p_teacher_name text,
  p_students_checked text,
  p_check_regular_sign boolean,
  p_check_mistakes_corrected boolean,
  p_check_index_dates boolean,
  p_check_neatness boolean,
  p_outcome text,
  p_stars integer DEFAULT NULL,
  p_fine_amount numeric DEFAULT NULL,
  p_notify_parent boolean DEFAULT false,
  p_remarks text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_inspection_id uuid;
  v_fined boolean;
  v_fine numeric;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can record an inspection';
  END IF;
  IF p_outcome NOT IN ('praise', 'warning', 'fine') THEN
    RAISE EXCEPTION 'Choose an outcome';
  END IF;
  IF p_teacher_id IS NULL THEN
    RAISE EXCEPTION 'Choose the assigned teacher';
  END IF;
  v_fined := (p_outcome = 'fine' AND coalesce(p_fine_amount, 0) > 0);
  v_fine := CASE WHEN v_fined THEN round(greatest(p_fine_amount, 0), 2) ELSE NULL END;
  INSERT INTO public.school_copy_inspections (
    inspection_date, class_name, section_name, subject, teacher_id, teacher_name,
    students_checked, check_regular_sign, check_mistakes_corrected,
    check_index_dates, check_neatness, outcome, stars, fine_amount, fined,
    notify_parent, remarks, inspected_by, inspected_by_name
  )
  VALUES (
    coalesce(p_inspection_date, current_date), p_class_name, nullif(p_section_name, ''),
    p_subject, p_teacher_id, coalesce(p_teacher_name, ''),
    coalesce(p_students_checked, ''), coalesce(p_check_regular_sign, false),
    coalesce(p_check_mistakes_corrected, false), coalesce(p_check_index_dates, false),
    coalesce(p_check_neatness, false), p_outcome,
    CASE WHEN p_outcome = 'praise' THEN p_stars ELSE NULL END,
    CASE WHEN v_fined THEN v_fine ELSE NULL END,
    v_fined, coalesce(p_notify_parent, false), coalesce(p_remarks, ''),
    auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), '')
  )
  RETURNING id INTO v_inspection_id;
  IF v_fined THEN
    INSERT INTO public.school_diary_fines (staff_user_id, staff_name, fine_date, amount, status, inspection_id)
    VALUES (p_teacher_id,
            coalesce((SELECT full_name FROM public.user_profiles WHERE id = p_teacher_id), p_teacher_name),
            coalesce(p_inspection_date, current_date), v_fine, 'pending', v_inspection_id);
  END IF;
  RETURN jsonb_build_object('id', v_inspection_id, 'fined', v_fined, 'fine_amount', v_fine);
END $$;
REVOKE EXECUTE ON FUNCTION public.copy_inspection_save(date, text, text, text, uuid, text, text, boolean, boolean, boolean, boolean, text, integer, numeric, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_inspection_save(date, text, text, text, uuid, text, text, boolean, boolean, boolean, boolean, text, integer, numeric, boolean, text) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_exercise_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text,
  subject text NOT NULL,
  unit_chapter text NOT NULL DEFAULT '',
  assigned_to uuid NOT NULL REFERENCES public.user_profiles (id) ON DELETE CASCADE,
  assigned_to_name text NOT NULL DEFAULT '',
  deadline date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'locked')),
  warning_issued boolean NOT NULL DEFAULT false,
  warning_note text NOT NULL DEFAULT '',
  fine_amount numeric(12,2),
  fined boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_exercise_tasks_assignee_idx
  ON public.school_exercise_tasks (assigned_to, deadline);
CREATE INDEX IF NOT EXISTS school_exercise_tasks_status_idx
  ON public.school_exercise_tasks (status, deadline);
CREATE TABLE IF NOT EXISTS public.school_exercise_submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id uuid NOT NULL REFERENCES public.school_exercise_tasks (id) ON DELETE CASCADE,
  submitted_by uuid NOT NULL DEFAULT auth.uid(),
  submitted_by_name text NOT NULL DEFAULT '',
  content_text text NOT NULL DEFAULT '',
  pages jsonb NOT NULL DEFAULT '[]'::jsonb,
  review_status text NOT NULL DEFAULT 'pending' CHECK (review_status IN ('pending', 'returned', 'approved')),
  review_remarks text NOT NULL DEFAULT '',
  stars integer CHECK (stars IS NULL OR stars BETWEEN 1 AND 5),
  reviewed_by uuid,
  reviewed_by_name text NOT NULL DEFAULT '',
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_exercise_submissions_task_idx
  ON public.school_exercise_submissions (task_id, updated_at);
ALTER TABLE public.school_exercise_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_exercise_submissions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "exercise_tasks_select_staff" ON public.school_exercise_tasks;
CREATE POLICY "exercise_tasks_select_staff" ON public.school_exercise_tasks
FOR SELECT TO authenticated
USING (true);
DROP POLICY IF EXISTS "exercise_submissions_select_staff" ON public.school_exercise_submissions;
CREATE POLICY "exercise_submissions_select_staff" ON public.school_exercise_submissions
FOR SELECT TO authenticated
USING (true);
GRANT SELECT ON public.school_exercise_tasks TO authenticated;
GRANT SELECT ON public.school_exercise_submissions TO authenticated;
CREATE OR REPLACE FUNCTION public.exercise_task_create(
  p_class_name text,
  p_section_name text,
  p_subject text,
  p_unit_chapter text,
  p_teacher_id uuid,
  p_deadline date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_teacher public.user_profiles%ROWTYPE;
  v_task_id uuid;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can assign exercises';
  END IF;
  IF p_deadline IS NULL THEN
    RAISE EXCEPTION 'Choose a submission deadline';
  END IF;
  SELECT * INTO v_teacher FROM public.user_profiles
  WHERE id = p_teacher_id AND role = 'teacher';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Choose an active teacher to assign this exercise to';
  END IF;
  INSERT INTO public.school_exercise_tasks (
    class_name, section_name, subject, unit_chapter,
    assigned_to, assigned_to_name, deadline, created_by, created_by_name
  )
  VALUES (
    p_class_name, nullif(btrim(coalesce(p_section_name, '')), ''), btrim(p_subject),
    btrim(coalesce(p_unit_chapter, '')), v_teacher.id, v_teacher.full_name, p_deadline,
    auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), '')
  )
  RETURNING id INTO v_task_id;
  RETURN jsonb_build_object('id', v_task_id);
END $$;
CREATE OR REPLACE FUNCTION public.exercise_task_extend(p_task_id uuid, p_new_deadline date)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_task public.school_exercise_tasks%ROWTYPE;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can extend deadlines';
  END IF;
  IF p_new_deadline IS NULL THEN
    RAISE EXCEPTION 'Choose the new deadline date';
  END IF;
  SELECT * INTO v_task FROM public.school_exercise_tasks WHERE id = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That exercise could not be found';
  END IF;
  IF v_task.status = 'locked' THEN
    RAISE EXCEPTION 'Approved exercises are locked; the deadline can no longer change';
  END IF;
  UPDATE public.school_exercise_tasks
  SET deadline = p_new_deadline, updated_at = now()
  WHERE id = p_task_id;
  RETURN jsonb_build_object('id', p_task_id, 'deadline', p_new_deadline);
END $$;
CREATE OR REPLACE FUNCTION public.exercise_task_warning(p_task_id uuid, p_note text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_task public.school_exercise_tasks%ROWTYPE;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can issue warnings';
  END IF;
  SELECT * INTO v_task FROM public.school_exercise_tasks WHERE id = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That exercise could not be found';
  END IF;
  UPDATE public.school_exercise_tasks
  SET warning_issued = true, warning_note = coalesce(p_note, ''), updated_at = now()
  WHERE id = p_task_id;
  RETURN jsonb_build_object('id', p_task_id, 'warning', true);
END $$;
CREATE OR REPLACE FUNCTION public.exercise_task_fine(p_task_id uuid, p_amount numeric)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_task public.school_exercise_tasks%ROWTYPE;
  v_fine numeric;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can issue fines';
  END IF;
  v_fine := round(greatest(coalesce(p_amount, 0), 0), 2);
  IF v_fine <= 0 THEN
    RAISE EXCEPTION 'Enter the fine amount in Rs';
  END IF;
  SELECT * INTO v_task FROM public.school_exercise_tasks WHERE id = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That exercise could not be found';
  END IF;
  -- Re-issuing before payroll runs replaces the pending fine instead of duplicating it.
  DELETE FROM public.school_diary_fines
  WHERE inspection_id = p_task_id AND status = 'pending' AND audit_id IS NULL;
  INSERT INTO public.school_diary_fines (
    staff_user_id, staff_name, fine_date, amount, status, inspection_id
  )
  VALUES (
    v_task.assigned_to,
    v_task.assigned_to_name,
    coalesce(v_task.deadline, current_date),
    v_fine, 'pending', p_task_id
  );
  UPDATE public.school_exercise_tasks
  SET fine_amount = v_fine, fined = true, updated_at = now()
  WHERE id = p_task_id;
  RETURN jsonb_build_object('id', p_task_id, 'fine', v_fine);
END $$;
CREATE OR REPLACE FUNCTION public.exercise_submit(
  p_task_id uuid,
  p_content_text text,
  p_pages jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_task public.school_exercise_tasks%ROWTYPE;
  v_pages jsonb;
  v_submission_id uuid;
BEGIN
  SELECT * INTO v_task FROM public.school_exercise_tasks WHERE id = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That exercise could not be found';
  END IF;
  IF v_task.assigned_to <> auth.uid() THEN
    RAISE EXCEPTION 'Only the assigned teacher can submit this exercise';
  END IF;
  IF v_task.status = 'locked' THEN
    RAISE EXCEPTION 'This exercise has been approved and locked — it can no longer be changed';
  END IF;
  IF current_date > v_task.deadline THEN
    RAISE EXCEPTION 'Deadline Expired — Upload Locked. Ask the office to extend the deadline.';
  END IF;
  IF coalesce(btrim(coalesce(p_content_text, '')), '') = ''
     AND coalesce(jsonb_array_length(coalesce(p_pages, '[]'::jsonb)), 0) = 0 THEN
    RAISE EXCEPTION 'Add the solved exercise text or at least one page photo';
  END IF;
  -- At most 6 page photos, each a data url kept under ~2.5 MB.
  SELECT coalesce(jsonb_agg(page), '[]'::jsonb) INTO v_pages
  FROM (
    SELECT page FROM jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) WITH ORDINALITY AS t(page, ord)
    WHERE ord <= 6 AND jsonb_typeof(page) = 'string' AND length(page::text) <= 3500000
  ) limited;
  IF btrim(coalesce(p_content_text, '')) = '' AND coalesce(jsonb_array_length(v_pages), 0) = 0 THEN
    RAISE EXCEPTION 'The uploaded pages were too large — try fewer or smaller photos';
  END IF;
  -- Keep at most 3 rows of history per task; the newest is the live one.
  INSERT INTO public.school_exercise_submissions (
    task_id, submitted_by, submitted_by_name, content_text, pages, review_status
  )
  VALUES (
    p_task_id, auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), ''),
    coalesce(btrim(p_content_text, ''), ''),
    v_pages,
    CASE WHEN v_task.deadline < current_date THEN 'pending' ELSE 'pending' END
  )
  RETURNING id INTO v_submission_id;
  UPDATE public.school_exercise_tasks SET updated_at = now() WHERE id = p_task_id;
  RETURN jsonb_build_object('id', v_submission_id, 'pages', coalesce(jsonb_array_length(v_pages), 0));
END $$;
CREATE OR REPLACE FUNCTION public.exercise_review(
  p_task_id uuid,
  p_action text,
  p_stars integer DEFAULT NULL,
  p_remarks text DEFAULT NULL,
  p_content_text text DEFAULT NULL,
  p_pages jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_task public.school_exercise_tasks%ROWTYPE;
  v_pages jsonb;
  v_reviewer text;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can review exercises';
  END IF;
  SELECT * INTO v_task FROM public.school_exercise_tasks WHERE id = p_task_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That exercise could not be found';
  END IF;
  IF p_action NOT IN ('approve', 'return', 'correct') THEN
    RAISE EXCEPTION 'Unknown review action';
  END IF;
  IF v_task.status = 'locked' THEN
    RAISE EXCEPTION 'This exercise is already approved and locked';
  END IF;
  v_reviewer := coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), '');
  IF p_action = 'return' THEN
    UPDATE public.school_exercise_tasks SET updated_at = now() WHERE id = p_task_id;
    INSERT INTO public.school_exercise_submissions (
      task_id, submitted_by, submitted_by_name, content_text, pages,
      review_status, review_remarks, reviewed_by, reviewed_by_name, reviewed_at
    )
    SELECT p_task_id, s.submitted_by, s.submitted_by_name, s.content_text, s.pages,
           'returned', coalesce(p_remarks, ''), auth.uid(), v_reviewer, now()
    FROM public.school_exercise_submissions s
    WHERE s.task_id = p_task_id
    ORDER BY s.updated_at DESC, s.created_at DESC
    LIMIT 1;
    RETURN jsonb_build_object('id', p_task_id, 'status', 'returned');
  END IF;
  IF p_action = 'correct' THEN
    SELECT coalesce(jsonb_agg(page), '[]'::jsonb) INTO v_pages
    FROM (
      SELECT page FROM jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) WITH ORDINALITY AS t(page, ord)
      WHERE ord <= 6 AND jsonb_typeof(page) = 'string' AND length(page::text) <= 3500000
    ) limited;
    IF coalesce(btrim(coalesce(p_content_text, '')), '') = ''
       AND coalesce(jsonb_array_length(v_pages), 0) = 0 THEN
      RAISE EXCEPTION 'Add the corrected text or at least one corrected page photo';
    END IF;
  END IF;
  UPDATE public.school_exercise_tasks
  SET status = 'locked', updated_at = now()
  WHERE id = p_task_id;
  INSERT INTO public.school_exercise_submissions (
    task_id, submitted_by, submitted_by_name, content_text, pages,
    review_status, review_remarks, stars, reviewed_by, reviewed_by_name, reviewed_at
  )
  VALUES (
    p_task_id, v_task.assigned_to, v_task.assigned_to_name,
    coalesce(btrim(coalesce(p_content_text, '')), ''), coalesce(v_pages, '[]'::jsonb),
    'approved', coalesce(p_remarks, ''),
    CASE WHEN p_action = 'approve' THEN least(greatest(coalesce(p_stars, 0), 0), 5) ELSE NULL END,
    auth.uid(), v_reviewer, now()
  );
  RETURN jsonb_build_object('id', p_task_id, 'status', 'locked');
END $$;
REVOKE EXECUTE ON FUNCTION public.exercise_task_create(text, text, text, text, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_task_create(text, text, text, text, uuid, date) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.exercise_task_extend(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_task_extend(uuid, date) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.exercise_task_warning(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_task_warning(uuid, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.exercise_task_fine(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_task_fine(uuid, numeric) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.exercise_submit(uuid, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_submit(uuid, text, jsonb) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.exercise_review(uuid, text, integer, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.exercise_review(uuid, text, integer, text, text, jsonb) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_term_syllabi (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  subject_name text NOT NULL,
  terms jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_note text NOT NULL DEFAULT '',
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_term_syllabi_class_subject_key
  ON public.school_term_syllabi (class_name, subject_name);
ALTER TABLE public.school_term_syllabi ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "term_syllabi_select_staff_and_portal" ON public.school_term_syllabi;
CREATE POLICY "term_syllabi_select_staff_and_portal" ON public.school_term_syllabi
FOR SELECT TO authenticated
USING (true);
GRANT SELECT ON public.school_term_syllabi TO authenticated;
CREATE OR REPLACE FUNCTION public.term_syllabus_save(
  p_class_name text,
  p_subject_name text,
  p_terms jsonb,
  p_source_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
  v_clean jsonb;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can save term syllabi';
  END IF;
  IF btrim(coalesce(p_class_name, '')) = '' OR btrim(coalesce(p_subject_name, '')) = '' THEN
    RAISE EXCEPTION 'Choose the class and subject';
  END IF;
  -- Keep only the three term lists, as plain arrays of non-empty chapter titles.
  SELECT jsonb_build_object(
    'first',  coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'first',  '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb),
    'second', coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'second', '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb),
    'final',  coalesce((SELECT jsonb_agg(t) FROM jsonb_array_elements(coalesce(p_terms->'final',  '[]'::jsonb)) t WHERE jsonb_typeof(t) = 'string' AND btrim(t::text, '"') <> ''), '[]'::jsonb)
  ) INTO v_clean;
  INSERT INTO public.school_term_syllabi (
    class_name, subject_name, terms, source_note, created_by, created_by_name, updated_at
  )
  VALUES (
    btrim(p_class_name), btrim(p_subject_name), v_clean,
    coalesce(btrim(coalesce(p_source_note, '')), ''),
    auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), ''),
    now()
  )
  ON CONFLICT (class_name, subject_name) DO UPDATE
  SET terms = v_clean,
      source_note = coalesce(btrim(coalesce(p_source_note, '')), ''),
      updated_at = now()
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id);
END $$;
CREATE OR REPLACE FUNCTION public.term_syllabus_delete(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can delete term syllabi';
  END IF;
  DELETE FROM public.school_term_syllabi WHERE id = p_id;
  RETURN jsonb_build_object('deleted', true);
END $$;
REVOKE EXECUTE ON FUNCTION public.term_syllabus_save(text, text, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.term_syllabus_save(text, text, jsonb, text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.term_syllabus_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.term_syllabus_delete(uuid) TO authenticated;
