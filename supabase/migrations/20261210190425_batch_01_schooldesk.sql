CREATE OR REPLACE FUNCTION public.is_exam_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
SELECT EXISTS (
  SELECT 1 FROM public.user_profiles
  WHERE id = auth.uid()
    AND role IN ('admin', 'teacher')
    AND status = 'active'
);
$function$;
REVOKE EXECUTE ON FUNCTION public.is_exam_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_exam_staff() TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_exam_types (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  period_start date,
  period_end date,
  sort_order integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_types_name_check
    CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  CONSTRAINT school_exam_types_period_check
    CHECK (period_start IS NULL OR period_end IS NULL OR period_end >= period_start)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_types_name_key
  ON public.school_exam_types (lower(btrim(name)));
CREATE TABLE IF NOT EXISTS public.school_exam_subjects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  subject_name text NOT NULL,
  max_marks numeric(6,2) NOT NULL DEFAULT 100,
  pass_marks numeric(6,2) NOT NULL DEFAULT 40,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_subjects_name_check
    CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_exam_subjects_class_check
    CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_exam_subjects_marks_check
    CHECK (max_marks > 0 AND pass_marks >= 0 AND pass_marks <= max_marks)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_subjects_key
  ON public.school_exam_subjects (exam_type_id, lower(btrim(class_name)), lower(btrim(subject_name)));
CREATE INDEX IF NOT EXISTS school_exam_subjects_class_idx
  ON public.school_exam_subjects (exam_type_id, class_name);
CREATE TABLE IF NOT EXISTS public.school_exam_marks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  subject_id uuid NOT NULL REFERENCES public.school_exam_subjects(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  obtained_marks numeric(6,2),
  is_absent boolean NOT NULL DEFAULT false,
  entered_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_marks_obtained_check
    CHECK (obtained_marks IS NULL OR (obtained_marks >= 0 AND obtained_marks <= 1000))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_marks_key
  ON public.school_exam_marks (student_id, subject_id);
CREATE INDEX IF NOT EXISTS school_exam_marks_exam_idx
  ON public.school_exam_marks (exam_type_id, class_name);
CREATE INDEX IF NOT EXISTS school_exam_marks_student_idx
  ON public.school_exam_marks (student_id);
CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  SELECT max_marks INTO v_max
  FROM public.school_exam_subjects
  WHERE id = NEW.subject_id;
  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF NEW.obtained_marks IS NOT NULL AND NEW.obtained_marks > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;
  IF NEW.obtained_marks IS NULL AND NEW.is_absent IS NOT TRUE THEN
    RAISE EXCEPTION 'Enter the marks or mark the student absent';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_exam_marks_validate() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_exam_marks_validate_trg ON public.school_exam_marks;
CREATE TRIGGER school_exam_marks_validate_trg
  BEFORE INSERT OR UPDATE ON public.school_exam_marks
  FOR EACH ROW EXECUTE FUNCTION public.school_exam_marks_validate();
INSERT INTO public.school_exam_types (name, sort_order)
SELECT v.name, v.sort_order
FROM (VALUES ('First Term', 1), ('Mid Term', 2), ('Annual Exam', 3)) AS v(name, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM public.school_exam_types);
ALTER TABLE public.school_exam_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_exam_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_exam_marks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_exam_types FROM anon, authenticated;
REVOKE ALL ON public.school_exam_subjects FROM anon, authenticated;
REVOKE ALL ON public.school_exam_marks FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_types TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_subjects TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_marks TO authenticated;
DROP POLICY IF EXISTS "Staff can read exams" ON public.school_exam_types;
CREATE POLICY "Staff can read exams"
ON public.school_exam_types FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exams" ON public.school_exam_types;
CREATE POLICY "Admins can add exams"
ON public.school_exam_types FOR INSERT
TO authenticated
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exams" ON public.school_exam_types;
CREATE POLICY "Admins can edit exams"
ON public.school_exam_types FOR UPDATE
TO authenticated
USING (is_admin())
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exams" ON public.school_exam_types;
CREATE POLICY "Admins can remove exams"
ON public.school_exam_types FOR DELETE
TO authenticated
USING (is_admin());
DROP POLICY IF EXISTS "Staff can read exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Staff can read exam subjects"
ON public.school_exam_subjects FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can add exam subjects"
ON public.school_exam_subjects FOR INSERT
TO authenticated
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can edit exam subjects"
ON public.school_exam_subjects FOR UPDATE
TO authenticated
USING (is_admin())
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can remove exam subjects"
ON public.school_exam_subjects FOR DELETE
TO authenticated
USING (is_admin());
DROP POLICY IF EXISTS "Staff and the student themselves can read exam marks" ON public.school_exam_marks;
CREATE POLICY "Staff and the student themselves can read exam marks"
ON public.school_exam_marks FOR SELECT
TO authenticated
USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can add exam marks"
ON public.school_exam_marks FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can edit exam marks"
ON public.school_exam_marks FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can remove exam marks"
ON public.school_exam_marks FOR DELETE
TO authenticated
USING (is_exam_staff());


CREATE TABLE IF NOT EXISTS public.school_ledger_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  account_type text NOT NULL CHECK (account_type IN ('income', 'expense')),
  is_active boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 100,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_ledger_accounts_type_name_key
  ON public.school_ledger_accounts (account_type, lower(btrim(name)));
INSERT INTO public.school_ledger_accounts (name, account_type, sort_order)
SELECT seed.name, seed.account_type, seed.sort_order
FROM (VALUES
  ('Tuition fee', 'income', 10),
  ('Admission fee', 'income', 20),
  ('Exam fee', 'income', 30),
  ('Transport fee', 'income', 40),
  ('Donations', 'income', 50),
  ('Rent of hall', 'income', 60),
  ('Sale of old furniture', 'income', 70),
  ('Miscellaneous income', 'income', 90),
  ('Salaries', 'expense', 10),
  ('Electricity bill', 'expense', 20),
  ('Water bill', 'expense', 30),
  ('Gas bill', 'expense', 40),
  ('Internet and telephone', 'expense', 50),
  ('Building repairs', 'expense', 60),
  ('Furniture and equipment', 'expense', 70),
  ('Stationery and printing', 'expense', 80),
  ('Examination expenses', 'expense', 90),
  ('Transport and fuel', 'expense', 100),
  ('Cleaning and maintenance', 'expense', 110),
  ('Marketing and advertising', 'expense', 120),
  ('Miscellaneous expense', 'expense', 190)
) AS seed(name, account_type, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM public.school_ledger_accounts);
ALTER TABLE public.school_ledger_accounts ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ledger_accounts TO authenticated;
DROP POLICY IF EXISTS "Staff can read ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Staff can read ledger accounts"
ON public.school_ledger_accounts FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Finance staff can add ledger accounts"
ON public.school_ledger_accounts FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Finance staff can edit ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Finance staff can edit ledger accounts"
ON public.school_ledger_accounts FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove ledger accounts" ON public.school_ledger_accounts;
CREATE POLICY "Admins can remove ledger accounts"
ON public.school_ledger_accounts FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE TABLE IF NOT EXISTS public.school_expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  expense_date date NOT NULL DEFAULT CURRENT_DATE,
  category_id uuid REFERENCES public.school_ledger_accounts(id) ON DELETE SET NULL,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_mode text NOT NULL DEFAULT 'cash',
  paid_to text,
  reference text,
  description text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_expenses_date_idx ON public.school_expenses (expense_date DESC);
CREATE INDEX IF NOT EXISTS school_expenses_category_idx ON public.school_expenses (category_id);
ALTER TABLE public.school_expenses ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_expenses TO authenticated;
DROP POLICY IF EXISTS "Staff can read expenses" ON public.school_expenses;
CREATE POLICY "Staff can read expenses"
ON public.school_expenses FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add expenses" ON public.school_expenses;
CREATE POLICY "Finance staff can add expenses"
ON public.school_expenses FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff() AND created_by = auth.uid());
DROP POLICY IF EXISTS "Finance staff can edit expenses" ON public.school_expenses;
CREATE POLICY "Finance staff can edit expenses"
ON public.school_expenses FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove expenses" ON public.school_expenses;
CREATE POLICY "Admins can remove expenses"
ON public.school_expenses FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE TABLE IF NOT EXISTS public.school_other_income (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  income_date date NOT NULL DEFAULT CURRENT_DATE,
  category_id uuid REFERENCES public.school_ledger_accounts(id) ON DELETE SET NULL,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_mode text NOT NULL DEFAULT 'cash',
  reference text,
  notes text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_other_income_date_idx ON public.school_other_income (income_date DESC);
CREATE INDEX IF NOT EXISTS school_other_income_category_idx ON public.school_other_income (category_id);
ALTER TABLE public.school_other_income ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_other_income TO authenticated;
DROP POLICY IF EXISTS "Staff can read other income" ON public.school_other_income;
CREATE POLICY "Staff can read other income"
ON public.school_other_income FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Finance staff can add other income" ON public.school_other_income;
CREATE POLICY "Finance staff can add other income"
ON public.school_other_income FOR INSERT
TO authenticated
WITH CHECK (public.is_fee_staff() AND created_by = auth.uid());
DROP POLICY IF EXISTS "Finance staff can edit other income" ON public.school_other_income;
CREATE POLICY "Finance staff can edit other income"
ON public.school_other_income FOR UPDATE
TO authenticated
USING (public.is_fee_staff())
WITH CHECK (public.is_fee_staff());
DROP POLICY IF EXISTS "Admins can remove other income" ON public.school_other_income;
CREATE POLICY "Admins can remove other income"
ON public.school_other_income FOR DELETE
TO authenticated
USING (public.is_admin());
CREATE OR REPLACE FUNCTION public.finance_ledger_entries(p_from date, p_to date)
RETURNS TABLE (
  entry_id bigint,
  entry_date date,
  created_at timestamptz,
  entry_kind text,
  account_id uuid,
  account_name text,
  reference text,
  description text,
  payment_mode text,
  debit numeric,
  credit numeric,
  balance numeric,
  is_voided boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row record;
  v_id bigint := 0;
  v_balance numeric := 0;
  v_debit numeric;
  v_credit numeric;
  v_fee_account uuid;
  v_fee_account_name text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  -- Every fee receipt is filed under the school's tuition head when one exists.
  SELECT a.id, a.name INTO v_fee_account, v_fee_account_name
  FROM public.school_ledger_accounts a
  WHERE a.account_type = 'income' AND lower(btrim(a.name)) = 'tuition fee'
  LIMIT 1;
  FOR v_row IN
    SELECT * FROM (
      SELECT
        p.payment_date AS entry_date,
        p.created_at AS created_at,
        'fee_collection'::text AS entry_kind,
        v_fee_account AS account_id,
        COALESCE(v_fee_account_name, 'Tuition fee') AS account_name,
        p.receipt_number AS reference,
        'Fee collected — ' || COALESCE(s.full_name, 'student')
          || CASE WHEN s.class_name IS NOT NULL THEN ' (' || s.class_name || ')' ELSE '' END AS description,
        p.method AS payment_mode,
        p.amount AS debit,
        0::numeric AS credit,
        p.voided AS is_voided
      FROM public.school_fee_payments p
      LEFT JOIN public.school_students s ON s.id = p.student_id
      WHERE (p_from IS NULL OR p.payment_date >= p_from)
        AND (p_to IS NULL OR p.payment_date <= p_to)
      UNION ALL
      SELECT
        o.income_date,
        o.created_at,
        'other_income'::text,
        o.category_id,
        COALESCE(oa.name, 'Uncategorised income'),
        o.reference,
        COALESCE(NULLIF(btrim(o.notes), ''), 'Other income'),
        o.payment_mode,
        o.amount,
        0::numeric,
        false
      FROM public.school_other_income o
      LEFT JOIN public.school_ledger_accounts oa ON oa.id = o.category_id
      WHERE (p_from IS NULL OR o.income_date >= p_from)
        AND (p_to IS NULL OR o.income_date <= p_to)
      UNION ALL
      SELECT
        e.expense_date,
        e.created_at,
        'expense'::text,
        e.category_id,
        COALESCE(ea.name, 'Uncategorised expense'),
        e.reference,
        COALESCE(NULLIF(btrim(e.description), ''), 'Expense')
          || CASE WHEN e.paid_to IS NOT NULL AND btrim(e.paid_to) <> '' THEN ' — paid to ' || e.paid_to ELSE '' END,
        e.payment_mode,
        0::numeric,
        e.amount,
        false
      FROM public.school_expenses e
      LEFT JOIN public.school_ledger_accounts ea ON ea.id = e.category_id
      WHERE (p_from IS NULL OR e.expense_date >= p_from)
        AND (p_to IS NULL OR e.expense_date <= p_to)
    ) AS ledger_rows
    ORDER BY ledger_rows.entry_date, ledger_rows.created_at
  LOOP
    -- A reversed receipt is shown so the history is complete, but it must not move
    -- the balance: the money was taken in and given back.
    v_debit := CASE WHEN v_row.is_voided THEN 0 ELSE COALESCE(v_row.debit, 0) END;
    v_credit := CASE WHEN v_row.is_voided THEN 0 ELSE COALESCE(v_row.credit, 0) END;
    v_balance := v_balance + v_debit - v_credit;
    v_id := v_id + 1;
    entry_id := v_id;
    entry_date := v_row.entry_date;
    created_at := v_row.created_at;
    entry_kind := v_row.entry_kind;
    account_id := v_row.account_id;
    account_name := v_row.account_name;
    reference := v_row.reference;
    description := v_row.description || CASE WHEN v_row.is_voided THEN ' (reversed)' ELSE '' END;
    payment_mode := v_row.payment_mode;
    debit := v_debit;
    credit := v_credit;
    balance := v_balance;
    is_voided := v_row.is_voided;
    RETURN NEXT;
  END LOOP;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.finance_ledger_entries(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.finance_ledger_entries(date, date) TO authenticated;


REVOKE ALL ON public.school_ledger_accounts FROM anon;
REVOKE ALL ON public.school_expenses FROM anon;
REVOKE ALL ON public.school_other_income FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_ledger_accounts FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_expenses FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_other_income FROM authenticated;


CREATE TABLE IF NOT EXISTS school_visiting_cards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  person_name text NOT NULL,
  designation text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  organization text NOT NULL DEFAULT '',
  card_type text NOT NULL DEFAULT 'staff' CHECK (card_type IN ('staff','visitor','guest')),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_visiting_cards ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_visiting_cards FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_visiting_cards FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_visiting_cards TO authenticated;
DROP POLICY IF EXISTS "utility_cards_select_staff" ON school_visiting_cards;
CREATE POLICY "utility_cards_select_staff" ON school_visiting_cards FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_cards_insert_office" ON school_visiting_cards;
CREATE POLICY "utility_cards_insert_office" ON school_visiting_cards FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_cards_update_office" ON school_visiting_cards;
CREATE POLICY "utility_cards_update_office" ON school_visiting_cards FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_cards_delete_admin" ON school_visiting_cards;
CREATE POLICY "utility_cards_delete_admin" ON school_visiting_cards FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_job_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  applicant_name text NOT NULL,
  position_applied text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  applied_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','shortlisted','rejected','hired')),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_job_applications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_job_applications FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_job_applications FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_job_applications TO authenticated;
DROP POLICY IF EXISTS "utility_jobs_select_staff" ON school_job_applications;
CREATE POLICY "utility_jobs_select_staff" ON school_job_applications FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_jobs_insert_office" ON school_job_applications;
CREATE POLICY "utility_jobs_insert_office" ON school_job_applications FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_jobs_update_office" ON school_job_applications;
CREATE POLICY "utility_jobs_update_office" ON school_job_applications FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_jobs_delete_admin" ON school_job_applications;
CREATE POLICY "utility_jobs_delete_admin" ON school_job_applications FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  event_date date NOT NULL,
  end_date date,
  location text NOT NULL DEFAULT '',
  description text,
  event_type text NOT NULL DEFAULT 'other' CHECK (event_type IN ('academic','cultural','sports','meeting','holiday','other')),
  status text NOT NULL DEFAULT 'upcoming' CHECK (status IN ('upcoming','completed','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_events FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_events FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_events TO authenticated;
DROP POLICY IF EXISTS "utility_events_select_staff" ON school_events;
CREATE POLICY "utility_events_select_staff" ON school_events FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_events_insert_office" ON school_events;
CREATE POLICY "utility_events_insert_office" ON school_events FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_events_update_office" ON school_events;
CREATE POLICY "utility_events_update_office" ON school_events FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_events_delete_admin" ON school_events;
CREATE POLICY "utility_events_delete_admin" ON school_events FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  body text NOT NULL DEFAULT '',
  audience text NOT NULL DEFAULT 'all' CHECK (audience IN ('all','staff','students','parents')),
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('normal','important','urgent')),
  start_date date NOT NULL DEFAULT CURRENT_DATE,
  end_date date,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
ALTER TABLE school_announcements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_announcements FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_announcements FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_announcements TO authenticated;
DROP POLICY IF EXISTS "utility_ann_select_staff" ON school_announcements;
CREATE POLICY "utility_ann_select_staff" ON school_announcements FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_ann_insert_office" ON school_announcements;
CREATE POLICY "utility_ann_insert_office" ON school_announcements FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_ann_update_office" ON school_announcements;
CREATE POLICY "utility_ann_update_office" ON school_announcements FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND role = 'office_assistant' AND status = 'active'
));
DROP POLICY IF EXISTS "utility_ann_delete_admin" ON school_announcements;
CREATE POLICY "utility_ann_delete_admin" ON school_announcements FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_timetables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL DEFAULT '',
  day_of_week smallint NOT NULL CHECK (day_of_week >= 0 AND day_of_week <= 6),
  period smallint NOT NULL CHECK (period >= 1 AND period <= 12),
  subject text NOT NULL DEFAULT '',
  teacher_name text NOT NULL DEFAULT '',
  start_time text NOT NULL DEFAULT '',
  end_time text NOT NULL DEFAULT '',
  room text NOT NULL DEFAULT '',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
CREATE INDEX IF NOT EXISTS school_timetables_class_day_idx
  ON school_timetables (class_name, section_name, day_of_week, period);
ALTER TABLE school_timetables ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_timetables FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_timetables FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_timetables TO authenticated;
DROP POLICY IF EXISTS "utility_tt_select_staff" ON school_timetables;
CREATE POLICY "utility_tt_select_staff" ON school_timetables FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "utility_tt_insert_office" ON school_timetables;
CREATE POLICY "utility_tt_insert_office" ON school_timetables FOR INSERT
TO authenticated WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
));
DROP POLICY IF EXISTS "utility_tt_update_office" ON school_timetables;
CREATE POLICY "utility_tt_update_office" ON school_timetables FOR UPDATE
TO authenticated USING (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
)) WITH CHECK (is_admin() OR EXISTS (
  SELECT 1 FROM user_profiles WHERE id = auth.uid() AND (role = 'office_assistant' OR role = 'teacher') AND status = 'active'
));
DROP POLICY IF EXISTS "utility_tt_delete_admin" ON school_timetables;
CREATE POLICY "utility_tt_delete_admin" ON school_timetables FOR DELETE
TO authenticated USING (is_admin());


CREATE TABLE IF NOT EXISTS school_academic_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  session_name text NOT NULL UNIQUE,
  start_date date,
  end_date date,
  is_current boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_academic_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_academic_sessions FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_academic_sessions FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_academic_sessions TO authenticated;
DROP POLICY IF EXISTS "setup_sessions_select_staff" ON school_academic_sessions;
CREATE POLICY "setup_sessions_select_staff" ON school_academic_sessions FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_sessions_insert_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_insert_admin" ON school_academic_sessions FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_sessions_update_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_update_admin" ON school_academic_sessions FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_sessions_delete_admin" ON school_academic_sessions;
CREATE POLICY "setup_sessions_delete_admin" ON school_academic_sessions FOR DELETE
TO authenticated USING (is_admin());
CREATE TABLE IF NOT EXISTS school_institution_profile (
  id text PRIMARY KEY DEFAULT 'default',
  school_name text NOT NULL DEFAULT '',
  school_name_urdu text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  email text NOT NULL DEFAULT '',
  website text NOT NULL DEFAULT '',
  affiliation_no text NOT NULL DEFAULT '',
  registration_no text NOT NULL DEFAULT '',
  logo_url text NOT NULL DEFAULT '',
  principal_name text NOT NULL DEFAULT '',
  established_year text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_institution_profile ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_institution_profile FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_institution_profile FROM authenticated;
GRANT SELECT, INSERT, UPDATE ON school_institution_profile TO authenticated;
DROP POLICY IF EXISTS "setup_profile_select_staff" ON school_institution_profile;
CREATE POLICY "setup_profile_select_staff" ON school_institution_profile FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_profile_insert_admin" ON school_institution_profile;
CREATE POLICY "setup_profile_insert_admin" ON school_institution_profile FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_profile_update_admin" ON school_institution_profile;
CREATE POLICY "setup_profile_update_admin" ON school_institution_profile FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
INSERT INTO school_institution_profile (id, school_name, school_name_urdu)
VALUES ('default', 'Ujala Public School', 'اجالا پبلک اسکول')
ON CONFLICT (id) DO NOTHING;
CREATE TABLE IF NOT EXISTS school_system_settings (
  id text PRIMARY KEY,
  category text NOT NULL DEFAULT 'General',
  value text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_system_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_system_settings FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_system_settings FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_system_settings TO authenticated;
DROP POLICY IF EXISTS "setup_settings_select_staff" ON school_system_settings;
CREATE POLICY "setup_settings_select_staff" ON school_system_settings FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_settings_insert_admin" ON school_system_settings;
CREATE POLICY "setup_settings_insert_admin" ON school_system_settings FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_settings_update_admin" ON school_system_settings;
CREATE POLICY "setup_settings_update_admin" ON school_system_settings FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_settings_delete_admin" ON school_system_settings;
CREATE POLICY "setup_settings_delete_admin" ON school_system_settings FOR DELETE
TO authenticated USING (is_admin());
INSERT INTO school_system_settings (id, category, value)
SELECT seed.id, seed.category, seed.value
FROM (VALUES
  ('default_session', 'Academic', '2026-2027'),
  ('school_opening_time', 'Timings', '08:00'),
  ('school_closing_time', 'Timings', '14:00'),
  ('default_fee_due_days', 'Fees', '10'),
  ('absentee_reminder_language', 'Communication', 'English')
) AS seed(id, category, value)
ON CONFLICT (id) DO NOTHING;
CREATE TABLE IF NOT EXISTS school_grading_scales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  grade text NOT NULL,
  min_percent numeric NOT NULL DEFAULT 0 CHECK (min_percent >= 0 AND min_percent <= 100),
  max_percent numeric NOT NULL DEFAULT 100 CHECK (max_percent >= 0 AND max_percent <= 100),
  gpa numeric NOT NULL DEFAULT 0,
  remarks text NOT NULL DEFAULT '',
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (min_percent <= max_percent)
);
ALTER TABLE school_grading_scales ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON school_grading_scales FROM anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON school_grading_scales FROM authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_grading_scales TO authenticated;
DROP POLICY IF EXISTS "setup_grading_select_staff" ON school_grading_scales;
CREATE POLICY "setup_grading_select_staff" ON school_grading_scales FOR SELECT
TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "setup_grading_insert_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_insert_admin" ON school_grading_scales FOR INSERT
TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_grading_update_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_update_admin" ON school_grading_scales FOR UPDATE
TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "setup_grading_delete_admin" ON school_grading_scales;
CREATE POLICY "setup_grading_delete_admin" ON school_grading_scales FOR DELETE
TO authenticated USING (is_admin());
INSERT INTO school_grading_scales (grade, min_percent, max_percent, gpa, remarks, sort_order)
SELECT seed.grade, seed.min_percent, seed.max_percent, seed.gpa, seed.remarks, seed.sort_order
FROM (VALUES
  ('A+', 80, 100, 4.00, 'Outstanding', 1),
  ('A', 70, 79.99, 3.50, 'Excellent', 2),
  ('B', 60, 69.99, 3.00, 'Very good', 3),
  ('C', 50, 59.99, 2.50, 'Good', 4),
  ('D', 40, 49.99, 2.00, 'Satisfactory', 5),
  ('F', 0, 39.99, 0.00, 'Needs improvement', 6)
) AS seed(grade, min_percent, max_percent, gpa, remarks, sort_order)
WHERE NOT EXISTS (SELECT 1 FROM school_grading_scales);


ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS photo_url text;
GRANT UPDATE (photo_url) ON public.user_profiles TO authenticated;


DO $$
DECLARE
  new_id uuid := gen_random_uuid();
  pseudo_email text := 'admin@schooldesk.local';
  plain_password text := 'Admin@123';
BEGIN
  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE role = 'admin') THEN
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = pseudo_email) THEN
    RETURN;
  END IF;
  INSERT INTO auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data, is_super_admin,
    confirmation_token, recovery_token,
    email_change, email_change_token_new, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token,
    email_change_confirm_status, is_sso_user, is_anonymous
  ) VALUES (
    '00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated',
    pseudo_email, extensions.crypt(plain_password, extensions.gen_salt('bf')),
    now(), now(), now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'role', 'admin'),
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    false,
    '', '', '', '', '', '', '', '',
    0, false, false
  );
  INSERT INTO auth.identities (
    id, user_id, identity_data, provider, provider_id,
    last_sign_in_at, created_at, updated_at
  ) VALUES (
    new_id, new_id,
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    'email', new_id::text, now(), now(), now()
  );
  INSERT INTO public.user_profiles (id, username, full_name, role, status)
  VALUES (new_id, 'admin', 'School Administrator', 'admin', 'active');
END $$;


CREATE TABLE IF NOT EXISTS public.school_class_off_days (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  off_date date NOT NULL,
  class_name text NOT NULL,
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  CONSTRAINT school_class_off_days_unique UNIQUE (off_date, class_name)
);
CREATE INDEX IF NOT EXISTS school_class_off_days_date_idx ON public.school_class_off_days (off_date);
ALTER TABLE public.school_class_off_days ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_off_days TO authenticated;
DROP POLICY IF EXISTS "Class off days are readable by signed-in users" ON public.school_class_off_days;
CREATE POLICY "Class off days are readable by signed-in users"
ON public.school_class_off_days FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Staff can add class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can add class off days"
ON public.school_class_off_days FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Staff can change class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can change class off days"
ON public.school_class_off_days FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Staff can remove class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can remove class off days"
ON public.school_class_off_days FOR DELETE
TO authenticated
USING (public.is_staff());


CREATE OR REPLACE FUNCTION public.assistant_student_results(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student public.school_students%ROWTYPE;
  v_allowed boolean;
  v_staff boolean;
  v_balance numeric;
  v_results jsonb;
BEGIN
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'not_found');
  END IF;
  v_staff := public.is_staff();
  v_allowed := v_staff
    OR public.own_student_id() = p_student_id
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid()
        AND psl.student_id = p_student_id
    );
  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_allowed');
  END IF;
  v_balance := GREATEST(0, COALESCE(v_student.fee_balance, 0));
  IF v_balance > 0 AND NOT v_staff THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'student_name', v_student.full_name,
      'class_name', v_student.class_name,
      'section_name', v_student.section_name,
      'due_amount', v_balance
    );
  END IF;
  SELECT COALESCE(jsonb_agg(to_jsonb(r) ORDER BY r.exam_name, r.subject_name), '[]'::jsonb)
    INTO v_results
  FROM (
    SELECT et.name AS exam_name,
           es.subject_name,
           m.obtained_marks,
           m.is_absent,
           es.max_marks,
           es.pass_marks
    FROM public.school_exam_marks m
    JOIN public.school_exam_subjects es ON es.id = m.subject_id
    JOIN public.school_exam_types et ON et.id = m.exam_type_id
    WHERE m.student_id = p_student_id
  ) r;
  RETURN jsonb_build_object(
    'blocked', false,
    'student_name', v_student.full_name,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name,
    'due_amount', v_balance,
    'results', v_results
  );
END $$;
REVOKE EXECUTE ON FUNCTION public.assistant_student_results(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assistant_student_results(uuid) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_homework (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL,
  subject_name text NOT NULL,
  title text NOT NULL,
  details text,
  homework_date date NOT NULL DEFAULT CURRENT_DATE,
  due_date date,
  attachment_url text,
  status text NOT NULL DEFAULT 'draft',
  assigned_by uuid,
  assigned_by_name text,
  published_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_status_check CHECK (status IN ('draft', 'published')),
  CONSTRAINT school_homework_title_check CHECK (length(btrim(title)) BETWEEN 2 AND 120),
  CONSTRAINT school_homework_subject_check CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_homework_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_due_check CHECK (due_date IS NULL OR due_date >= homework_date)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_key
  ON public.school_homework (
    lower(btrim(class_name)),
    lower(btrim(section_name)),
    lower(btrim(subject_name)),
    homework_date
  );
CREATE INDEX IF NOT EXISTS school_homework_class_date_idx
  ON public.school_homework (class_name, section_name, homework_date DESC);
CREATE INDEX IF NOT EXISTS school_homework_date_idx
  ON public.school_homework (homework_date DESC);
CREATE TABLE IF NOT EXISTS public.school_homework_completions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id uuid NOT NULL REFERENCES public.school_homework(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending',
  remarks text,
  marked_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_completions_status_check
    CHECK (status IN ('pending', 'submitted', 'late', 'missing'))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_completions_key
  ON public.school_homework_completions (homework_id, student_id);
CREATE INDEX IF NOT EXISTS school_homework_completions_student_idx
  ON public.school_homework_completions (student_id);
CREATE OR REPLACE FUNCTION public.school_homework_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'published' AND NEW.published_at IS NULL THEN
    NEW.published_at := now();
  END IF;
  IF NEW.status = 'draft' THEN
    NEW.published_at := NULL;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_homework_validate() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_homework_validate_trg ON public.school_homework;
CREATE TRIGGER school_homework_validate_trg
  BEFORE INSERT OR UPDATE ON public.school_homework
  FOR EACH ROW EXECUTE FUNCTION public.school_homework_validate();
CREATE OR REPLACE FUNCTION public.portal_homework()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_staff boolean;
  v_students jsonb;
  v_entries jsonb;
BEGIN
  v_staff := public.is_staff();
  -- The records this account is allowed to see: a student's own record, or a
  -- parent's linked children. Staff have the full module and get nothing here.
  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  INTO v_students
  FROM (
    SELECT s.id,
           s.full_name,
           s.class_name,
           s.section_name,
           GREATEST(0, COALESCE(s.fee_balance, 0)) AS due_amount
    FROM public.school_students s
    WHERE s.status = 'active'
      AND (
        s.id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid()
            AND psl.student_id = s.id
        )
      )
  ) t;
  -- A pending balance holds homework back for a parent or a student, exactly as
  -- it does for exam results. Staff are never held back.
  IF NOT v_staff AND EXISTS (
    SELECT 1
    FROM jsonb_array_elements(v_students) AS e
    WHERE (e->>'due_amount')::numeric > 0
  ) THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'students', v_students,
      'due_amount', (
        SELECT COALESCE(SUM((e->>'due_amount')::numeric), 0)
        FROM jsonb_array_elements(v_students) AS e
      ),
      'entries', '[]'::jsonb
    );
  END IF;
  -- Only published homework is ever returned, and only for the classes the
  -- linked records are actually in.
  SELECT COALESCE(jsonb_agg(row_to_json(h) ORDER BY h.homework_date DESC, h.subject_name), '[]'::jsonb)
  INTO v_entries
  FROM (
    SELECT hw.id,
           hw.class_name,
           hw.section_name,
           hw.subject_name,
           hw.title,
           hw.details,
           hw.homework_date,
           hw.due_date,
           hw.attachment_url,
           hw.assigned_by_name,
           hw.published_at,
           hw.created_at,
           COALESCE(
             (SELECT jsonb_agg(jsonb_build_object(
                       'student_id', c.student_id,
                       'status', c.status,
                       'remarks', c.remarks))
              FROM public.school_homework_completions c
              WHERE c.homework_id = hw.id
                AND c.student_id IN (
                  SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_students) AS e
                )),
             '[]'::jsonb
           ) AS completions
    FROM public.school_homework hw
    WHERE hw.status = 'published'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements(v_students) AS e
        WHERE e->>'class_name' = hw.class_name
          AND e->>'section_name' = hw.section_name
      )
      AND hw.homework_date >= (CURRENT_DATE - INTERVAL '60 days')
    ORDER BY hw.homework_date DESC, hw.subject_name
    LIMIT 200
  ) h;
  RETURN jsonb_build_object(
    'blocked', false,
    'students', v_students,
    'entries', v_entries
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.portal_homework() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_homework() TO authenticated;
ALTER TABLE public.school_homework ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_homework_completions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_homework FROM anon, authenticated;
REVOKE ALL ON public.school_homework_completions FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework_completions TO authenticated;
DROP POLICY IF EXISTS "Staff can read homework" ON public.school_homework;
CREATE POLICY "Staff can read homework"
ON public.school_homework FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Teachers can add homework" ON public.school_homework;
CREATE POLICY "Teachers can add homework"
ON public.school_homework FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can edit homework" ON public.school_homework;
CREATE POLICY "Teachers can edit homework"
ON public.school_homework FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can remove homework" ON public.school_homework;
CREATE POLICY "Teachers can remove homework"
ON public.school_homework FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff can read homework completions" ON public.school_homework_completions;
CREATE POLICY "Staff can read homework completions"
ON public.school_homework_completions FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Teachers can record homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can record homework completions"
ON public.school_homework_completions FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can update homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can update homework completions"
ON public.school_homework_completions FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Teachers can remove homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can remove homework completions"
ON public.school_homework_completions FOR DELETE
TO authenticated
USING (is_exam_staff());