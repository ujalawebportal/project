/*
# Fix allowance sum in admin_pay_staff_salary

1. Fixed Functions
- `admin_pay_staff_salary(...)`: the previous apply of the diary-fine migration contained a
  typo — the allowance sum added the medical allowance twice and omitted the other
  allowance. This restores the original, correct sum (house rent + conveyance + medical +
  other) while keeping the diary-fine deduction integration.
2. Notes
- Idempotent CREATE OR REPLACE; body otherwise identical to the diary-fine version.
*/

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
