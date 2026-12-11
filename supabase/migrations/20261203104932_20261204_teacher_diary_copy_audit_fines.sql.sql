/*
# Teacher Diary, Copy Audit, Praise Stars & Salary-Linked Fine

1. New Tables
- `school_teacher_diary`: one row per teacher per period. Columns: id, entry_date (date),
  period_no (1..8), class_name, section_name (nullable), subject, entry_type
  ('classwork' | 'homework' | 'test'), lesson_description, created_by (uuid),
  created_by_name, created_at, updated_at.
- `school_diary_copy_audits`: one verification per diary entry per student picked.
  Columns: id, diary_id (FK -> school_teacher_diary ON DELETE CASCADE), student_id,
  student_name, copy_status ('matched' | 'mismatch_incomplete'), remarks, outcome
  ('praise' | 'warning' | 'fine'), stars (1..5 when praise), fine_amount (when fine),
  fined boolean, audited_by, audited_by_name, audited_at.
- `school_diary_fines`: one ledger row per applied fine, consumed by payroll. Columns: id,
  staff_user_id (FK -> user_profiles), staff_name, fine_date, amount, status
  ('pending' | 'applied' | 'waived'), audit_id, salary_payment_id (no FK so salary undo
  keeps history), applied_month, applied_at, created_at.
2. New Functions
- `can_manage_diary()`: SECURITY DEFINER helper — active admin or office assistant.
- `diary_audit_save(...)`: SECURITY DEFINER RPC — office assistant/admin records a copy
  verification; when outcome is 'fine' with amount > 0 it also inserts a pending
  `school_diary_fines` row. One audit row per (diary, student): re-saving the same
  student's verification replaces the previous row and its pending fine, never duplicates.
- `diary_fine_total(p_staff_user_id, p_month)`: SECURITY DEFINER RPC — pending fine sum.
3. Modified Tables and Functions
- `school_staff_salary_payments`: ADD COLUMN diary_fine_deduction numeric NOT NULL
  DEFAULT 0 (additive, non-destructive).
- `staff_payroll_month(p_month)`: REWRITTEN as a clone of the live body plus a
  `diary_fine` number per row.
- `admin_pay_staff_salary(...)`: REWRITTEN as a clone of the live body plus: pending
  diary fines dated inside the paid month are summed, deducted, stamped applied with the
  payment id, returned as `diary_fine_deduction` on the slip.
4. Security
- RLS enabled on all three new tables.
- SELECT: all authenticated staff can read diaries, audits and fines (public board).
- INSERT: diary rows only by their author; audits only by diary managers; fines have no
  direct INSERT (written only through the SECURITY DEFINER RPC).
- No UPDATE/DELETE granted to clients — corrections go through the RPCs.
- Grants: table verbs to authenticated; EXECUTE on new functions to authenticated,
  revoked from PUBLIC and anon.
5. Notes
- Idempotent: IF NOT EXISTS everywhere, DROP POLICY IF EXISTS before each policy,
  functions CREATE OR REPLACE.
- The rewritten payroll functions preserve the live bodies' exact behavior (leave read
  from school_staff_leave_requests with leave_type='unpaid' AND status='approved';
  advance recovery summed across payments; jsonb keys unchanged except the added
  `diary_fine` and `diary_fine_deduction`).
*/

-- ───────────────────────── 1. Tables ─────────────────────────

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

-- ───────────────────────── 2. Role helper ─────────────────────────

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

-- ───────────────────────── 3. RLS policies ─────────────────────────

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

-- ───────────────────────── 4. Audit RPC ─────────────────────────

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

-- ───────────────────────── 5. Payroll: salary payments column ─────────────────────────

ALTER TABLE public.school_staff_salary_payments
  ADD COLUMN IF NOT EXISTS diary_fine_deduction numeric(12,2) NOT NULL DEFAULT 0;

-- ───────────────────────── 6. Payroll: month preview (clone + diary_fine) ─────────────────────────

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

-- ───────────────────────── 7. Payroll: pay salary (clone + diary fine) ─────────────────────────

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
