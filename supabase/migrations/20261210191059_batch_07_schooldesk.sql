CREATE TABLE IF NOT EXISTS public.school_exam_datesheet (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  exam_date date NOT NULL,
  weekday text,
  subject_name text NOT NULL,
  start_time text,
  end_time text,
  room_number text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_datesheet_name_check
    CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60 AND length(btrim(class_name)) BETWEEN 1 AND 40)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_datesheet_key
  ON public.school_exam_datesheet (exam_type_id, lower(btrim(class_name)), exam_date, lower(btrim(subject_name)));
CREATE INDEX IF NOT EXISTS school_exam_datesheet_class_idx
  ON public.school_exam_datesheet (exam_type_id, class_name, exam_date);
CREATE TABLE IF NOT EXISTS public.school_grade_remarks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  grade text NOT NULL,
  remark text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_grade_remarks_grade_check CHECK (length(btrim(grade)) BETWEEN 1 AND 3),
  CONSTRAINT school_grade_remarks_remark_check CHECK (length(btrim(remark)) BETWEEN 1 AND 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_grade_remarks_key
  ON public.school_grade_remarks (lower(btrim(grade)));
CREATE TABLE IF NOT EXISTS public.school_conditional_pass (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  failed_subjects text NOT NULL,
  condition_note text NOT NULL,
  decision_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_conditional_pass_note_check
    CHECK (length(btrim(failed_subjects)) BETWEEN 1 AND 240 AND length(btrim(condition_note)) BETWEEN 1 AND 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_conditional_pass_key
  ON public.school_conditional_pass (exam_type_id, student_id);
CREATE TABLE IF NOT EXISTS public.school_class_tests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  test_date date NOT NULL,
  class_name text NOT NULL,
  subject_name text NOT NULL,
  max_marks numeric(6,2) NOT NULL DEFAULT 10,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_class_tests_title_check CHECK (length(btrim(title)) BETWEEN 2 AND 80),
  CONSTRAINT school_class_tests_max_check CHECK (max_marks > 0)
);
CREATE INDEX IF NOT EXISTS school_class_tests_class_idx
  ON public.school_class_tests (class_name, test_date);
CREATE TABLE IF NOT EXISTS public.school_class_test_marks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  test_id uuid NOT NULL REFERENCES public.school_class_tests(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  obtained_marks numeric(6,2),
  is_absent boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_class_test_marks_check
    CHECK (obtained_marks IS NULL OR (obtained_marks >= 0 AND obtained_marks <= 1000))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_class_test_marks_key
  ON public.school_class_test_marks (test_id, student_id);
CREATE INDEX IF NOT EXISTS school_class_test_marks_test_idx
  ON public.school_class_test_marks (test_id);
CREATE TABLE IF NOT EXISTS public.school_board_results (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  board_name text NOT NULL,
  exam_year integer NOT NULL,
  board_roll_number text NOT NULL,
  total_marks numeric(6,2) NOT NULL,
  obtained_marks numeric(6,2) NOT NULL,
  grade_division text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_board_results_year_check
    CHECK (exam_year BETWEEN 2000 AND 2100
      AND length(btrim(board_name)) BETWEEN 1 AND 80
      AND length(btrim(board_roll_number)) BETWEEN 1 AND 30
      AND total_marks > 0
      AND obtained_marks >= 0
      AND obtained_marks <= total_marks)
);
CREATE INDEX IF NOT EXISTS school_board_results_student_idx
  ON public.school_board_results (student_id, exam_year);
INSERT INTO public.school_grade_remarks (grade, remark)
SELECT v.grade, v.remark
FROM (VALUES
  ('A+', 'Outstanding performance. Keep up the excellent work.'),
  ('A', 'Excellent result. A very good command of the subject.'),
  ('B', 'Good work. With a little more effort an even better result is within reach.'),
  ('C', 'Fair result. More consistent revision is needed.'),
  ('D', 'Pass. Needs regular study and support to improve.'),
  ('F', 'Needs improvement. Please meet the class teacher to plan the way forward.')
) AS v(grade, remark)
WHERE NOT EXISTS (SELECT 1 FROM public.school_grade_remarks);
ALTER TABLE public.school_exam_datesheet ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_grade_remarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_conditional_pass ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_class_tests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_class_test_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_board_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_exam_datesheet FROM anon, authenticated;
REVOKE ALL ON public.school_grade_remarks FROM anon, authenticated;
REVOKE ALL ON public.school_conditional_pass FROM anon, authenticated;
REVOKE ALL ON public.school_class_tests FROM anon, authenticated;
REVOKE ALL ON public.school_class_test_marks FROM anon, authenticated;
REVOKE ALL ON public.school_board_results FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_datesheet TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_grade_remarks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_conditional_pass TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_tests TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_test_marks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_board_results TO authenticated;
DROP POLICY IF EXISTS "Staff can read exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Staff can read exam datesheets"
ON public.school_exam_datesheet FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can add exam datesheets"
ON public.school_exam_datesheet FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can edit exam datesheets"
ON public.school_exam_datesheet FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can remove exam datesheets"
ON public.school_exam_datesheet FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff can read grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Staff can read grade remarks"
ON public.school_grade_remarks FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can add grade remarks"
ON public.school_grade_remarks FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can edit grade remarks"
ON public.school_grade_remarks FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can remove grade remarks"
ON public.school_grade_remarks FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Staff or the student can read conditional pass"
ON public.school_conditional_pass FOR SELECT
TO authenticated
USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Admins can add conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can add conditional pass"
ON public.school_conditional_pass FOR INSERT
TO authenticated
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can edit conditional pass"
ON public.school_conditional_pass FOR UPDATE
TO authenticated
USING (is_admin())
WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can remove conditional pass"
ON public.school_conditional_pass FOR DELETE
TO authenticated
USING (is_admin());
DROP POLICY IF EXISTS "Staff can read class tests" ON public.school_class_tests;
CREATE POLICY "Staff can read class tests"
ON public.school_class_tests FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can add class tests"
ON public.school_class_tests FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can edit class tests"
ON public.school_class_tests FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can remove class tests"
ON public.school_class_tests FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read class test marks" ON public.school_class_test_marks;
CREATE POLICY "Staff or the student can read class test marks"
ON public.school_class_test_marks FOR SELECT
TO authenticated
USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can add class test marks"
ON public.school_class_test_marks FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can edit class test marks"
ON public.school_class_test_marks FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can remove class test marks"
ON public.school_class_test_marks FOR DELETE
TO authenticated
USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read board results" ON public.school_board_results;
CREATE POLICY "Staff or the student can read board results"
ON public.school_board_results FOR SELECT
TO authenticated
USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add board results" ON public.school_board_results;
CREATE POLICY "Exam staff can add board results"
ON public.school_board_results FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit board results" ON public.school_board_results;
CREATE POLICY "Exam staff can edit board results"
ON public.school_board_results FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove board results" ON public.school_board_results;
CREATE POLICY "Exam staff can remove board results"
ON public.school_board_results FOR DELETE
TO authenticated
USING (is_exam_staff());


CREATE OR REPLACE FUNCTION public.is_exam_staff()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
SELECT EXISTS (
  SELECT 1 FROM public.user_profiles
  WHERE id = auth.uid() AND role IN ('admin', 'teacher') AND status = 'active'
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
  min_pass_percentage numeric(5,2) NOT NULL DEFAULT 40,
  passing_rule text NOT NULL DEFAULT 'both',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_types_name_check CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  CONSTRAINT school_exam_types_period_check CHECK (period_start IS NULL OR period_end IS NULL OR period_end >= period_start)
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
  paper_split boolean NOT NULL DEFAULT false,
  paper_a_max numeric(6,2) NOT NULL DEFAULT 50,
  paper_b_max numeric(6,2) NOT NULL DEFAULT 50,
  is_compulsory boolean NOT NULL DEFAULT true,
  is_grade_only boolean NOT NULL DEFAULT false,
  is_optional boolean NOT NULL DEFAULT false,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_subjects_name_check CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_exam_subjects_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_exam_subjects_marks_check CHECK (max_marks > 0 AND pass_marks >= 0 AND pass_marks <= max_marks)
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
  paper_a_marks numeric(6,2),
  paper_b_marks numeric(6,2),
  entered_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_marks_obtained_check CHECK (obtained_marks IS NULL OR (obtained_marks >= 0 AND obtained_marks <= 1000))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_marks_key
  ON public.school_exam_marks (student_id, subject_id);
CREATE INDEX IF NOT EXISTS school_exam_marks_exam_idx
  ON public.school_exam_marks (exam_type_id, class_name);
CREATE INDEX IF NOT EXISTS school_exam_marks_student_idx
  ON public.school_exam_marks (student_id);
ALTER TABLE public.school_exam_types
  ADD COLUMN IF NOT EXISTS min_pass_percentage numeric(5,2) NOT NULL DEFAULT 40,
  ADD COLUMN IF NOT EXISTS passing_rule text NOT NULL DEFAULT 'both';
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS is_compulsory boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS is_grade_only boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS is_optional boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS sort_order integer NOT NULL DEFAULT 0;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_exam_types_min_pass_check') THEN
    ALTER TABLE public.school_exam_types
      ADD CONSTRAINT school_exam_types_min_pass_check CHECK (min_pass_percentage >= 0 AND min_pass_percentage <= 100);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_exam_types_passing_rule_check') THEN
    ALTER TABLE public.school_exam_types
      ADD CONSTRAINT school_exam_types_passing_rule_check CHECK (passing_rule IN ('aggregate', 'compulsory', 'both'));
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  SELECT max_marks INTO v_max FROM public.school_exam_subjects WHERE id = NEW.subject_id;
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
CREATE POLICY "Staff can read exams" ON public.school_exam_types FOR SELECT TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exams" ON public.school_exam_types;
CREATE POLICY "Admins can add exams" ON public.school_exam_types FOR INSERT TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exams" ON public.school_exam_types;
CREATE POLICY "Admins can edit exams" ON public.school_exam_types FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exams" ON public.school_exam_types;
CREATE POLICY "Admins can remove exams" ON public.school_exam_types FOR DELETE TO authenticated USING (is_admin());
DROP POLICY IF EXISTS "Staff can read exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Staff can read exam subjects" ON public.school_exam_subjects FOR SELECT TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "Admins can add exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can add exam subjects" ON public.school_exam_subjects FOR INSERT TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can edit exam subjects" ON public.school_exam_subjects FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove exam subjects" ON public.school_exam_subjects;
CREATE POLICY "Admins can remove exam subjects" ON public.school_exam_subjects FOR DELETE TO authenticated USING (is_admin());
DROP POLICY IF EXISTS "Staff and the student themselves can read exam marks" ON public.school_exam_marks;
CREATE POLICY "Staff and the student themselves can read exam marks" ON public.school_exam_marks FOR SELECT TO authenticated USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can add exam marks" ON public.school_exam_marks FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can edit exam marks" ON public.school_exam_marks FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove exam marks" ON public.school_exam_marks;
CREATE POLICY "Exam staff can remove exam marks" ON public.school_exam_marks FOR DELETE TO authenticated USING (is_exam_staff());


CREATE TABLE IF NOT EXISTS public.school_exam_datesheet (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  exam_date date NOT NULL,
  weekday text,
  subject_name text NOT NULL,
  start_time text,
  end_time text,
  room_number text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_exam_datesheet_name_check
    CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60 AND length(btrim(class_name)) BETWEEN 1 AND 40)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_exam_datesheet_key
  ON public.school_exam_datesheet (exam_type_id, lower(btrim(class_name)), exam_date, lower(btrim(subject_name)));
CREATE INDEX IF NOT EXISTS school_exam_datesheet_class_idx
  ON public.school_exam_datesheet (exam_type_id, class_name, exam_date);
CREATE TABLE IF NOT EXISTS public.school_grade_remarks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  grade text NOT NULL,
  remark text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_grade_remarks_grade_check CHECK (length(btrim(grade)) BETWEEN 1 AND 3),
  CONSTRAINT school_grade_remarks_remark_check CHECK (length(btrim(remark)) BETWEEN 1 AND 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_grade_remarks_key
  ON public.school_grade_remarks (lower(btrim(grade)));
CREATE TABLE IF NOT EXISTS public.school_conditional_pass (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  failed_subjects text NOT NULL,
  condition_note text NOT NULL,
  decision_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_conditional_pass_note_check
    CHECK (length(btrim(failed_subjects)) BETWEEN 1 AND 240 AND length(btrim(condition_note)) BETWEEN 1 AND 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_conditional_pass_key
  ON public.school_conditional_pass (exam_type_id, student_id);
CREATE TABLE IF NOT EXISTS public.school_class_tests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  test_date date NOT NULL,
  class_name text NOT NULL,
  subject_name text NOT NULL,
  max_marks numeric(6,2) NOT NULL DEFAULT 10,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_class_tests_title_check CHECK (length(btrim(title)) BETWEEN 2 AND 80),
  CONSTRAINT school_class_tests_max_check CHECK (max_marks > 0)
);
CREATE INDEX IF NOT EXISTS school_class_tests_class_idx
  ON public.school_class_tests (class_name, test_date);
CREATE TABLE IF NOT EXISTS public.school_class_test_marks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  test_id uuid NOT NULL REFERENCES public.school_class_tests(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  obtained_marks numeric(6,2),
  is_absent boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_class_test_marks_check
    CHECK (obtained_marks IS NULL OR (obtained_marks >= 0 AND obtained_marks <= 1000))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_class_test_marks_key
  ON public.school_class_test_marks (test_id, student_id);
CREATE INDEX IF NOT EXISTS school_class_test_marks_test_idx
  ON public.school_class_test_marks (test_id);
CREATE TABLE IF NOT EXISTS public.school_board_results (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  class_name text NOT NULL,
  board_name text NOT NULL,
  exam_year integer NOT NULL,
  board_roll_number text NOT NULL,
  total_marks numeric(6,2) NOT NULL,
  obtained_marks numeric(6,2) NOT NULL,
  grade_division text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_board_results_year_check
    CHECK (exam_year BETWEEN 2000 AND 2100
      AND length(btrim(board_name)) BETWEEN 1 AND 80
      AND length(btrim(board_roll_number)) BETWEEN 1 AND 30
      AND total_marks > 0
      AND obtained_marks >= 0
      AND obtained_marks <= total_marks)
);
CREATE INDEX IF NOT EXISTS school_board_results_student_idx
  ON public.school_board_results (student_id, exam_year);
INSERT INTO public.school_grade_remarks (grade, remark)
SELECT v.grade, v.remark
FROM (VALUES
  ('A+', 'Outstanding performance. Keep up the excellent work.'),
  ('A', 'Excellent result. A very good command of the subject.'),
  ('B', 'Good work. With a little more effort an even better result is within reach.'),
  ('C', 'Fair result. More consistent revision is needed.'),
  ('D', 'Pass. Needs regular study and support to improve.'),
  ('F', 'Needs improvement. Please meet the class teacher to plan the way forward.')
) AS v(grade, remark)
WHERE NOT EXISTS (SELECT 1 FROM public.school_grade_remarks);
ALTER TABLE public.school_exam_datesheet ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_grade_remarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_conditional_pass ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_class_tests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_class_test_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_board_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_exam_datesheet FROM anon, authenticated;
REVOKE ALL ON public.school_grade_remarks FROM anon, authenticated;
REVOKE ALL ON public.school_conditional_pass FROM anon, authenticated;
REVOKE ALL ON public.school_class_tests FROM anon, authenticated;
REVOKE ALL ON public.school_class_test_marks FROM anon, authenticated;
REVOKE ALL ON public.school_board_results FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_exam_datesheet TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_grade_remarks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_conditional_pass TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_tests TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_test_marks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_board_results TO authenticated;
DROP POLICY IF EXISTS "Staff can read exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Staff can read exam datesheets" ON public.school_exam_datesheet FOR SELECT TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can add exam datesheets" ON public.school_exam_datesheet FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can edit exam datesheets" ON public.school_exam_datesheet FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove exam datesheets" ON public.school_exam_datesheet;
CREATE POLICY "Exam staff can remove exam datesheets" ON public.school_exam_datesheet FOR DELETE TO authenticated USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff can read grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Staff can read grade remarks" ON public.school_grade_remarks FOR SELECT TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can add grade remarks" ON public.school_grade_remarks FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can edit grade remarks" ON public.school_grade_remarks FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove grade remarks" ON public.school_grade_remarks;
CREATE POLICY "Exam staff can remove grade remarks" ON public.school_grade_remarks FOR DELETE TO authenticated USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Staff or the student can read conditional pass" ON public.school_conditional_pass FOR SELECT TO authenticated USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Admins can add conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can add conditional pass" ON public.school_conditional_pass FOR INSERT TO authenticated WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can edit conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can edit conditional pass" ON public.school_conditional_pass FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
DROP POLICY IF EXISTS "Admins can remove conditional pass" ON public.school_conditional_pass;
CREATE POLICY "Admins can remove conditional pass" ON public.school_conditional_pass FOR DELETE TO authenticated USING (is_admin());
DROP POLICY IF EXISTS "Staff can read class tests" ON public.school_class_tests;
CREATE POLICY "Staff can read class tests" ON public.school_class_tests FOR SELECT TO authenticated USING (is_staff());
DROP POLICY IF EXISTS "Exam staff can add class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can add class tests" ON public.school_class_tests FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can edit class tests" ON public.school_class_tests FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove class tests" ON public.school_class_tests;
CREATE POLICY "Exam staff can remove class tests" ON public.school_class_tests FOR DELETE TO authenticated USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read class test marks" ON public.school_class_test_marks;
CREATE POLICY "Staff or the student can read class test marks" ON public.school_class_test_marks FOR SELECT TO authenticated USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can add class test marks" ON public.school_class_test_marks FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can edit class test marks" ON public.school_class_test_marks FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove class test marks" ON public.school_class_test_marks;
CREATE POLICY "Exam staff can remove class test marks" ON public.school_class_test_marks FOR DELETE TO authenticated USING (is_exam_staff());
DROP POLICY IF EXISTS "Staff or the student can read board results" ON public.school_board_results;
CREATE POLICY "Staff or the student can read board results" ON public.school_board_results FOR SELECT TO authenticated USING (is_staff() OR student_id = own_student_id());
DROP POLICY IF EXISTS "Exam staff can add board results" ON public.school_board_results;
CREATE POLICY "Exam staff can add board results" ON public.school_board_results FOR INSERT TO authenticated WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit board results" ON public.school_board_results;
CREATE POLICY "Exam staff can edit board results" ON public.school_board_results FOR UPDATE TO authenticated USING (is_exam_staff()) WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove board results" ON public.school_board_results;
CREATE POLICY "Exam staff can remove board results" ON public.school_board_results FOR DELETE TO authenticated USING (is_exam_staff());


ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS grade text;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_exam_marks_grade_check') THEN
    ALTER TABLE public.school_exam_marks
      ADD CONSTRAINT school_exam_marks_grade_check
      CHECK (grade IS NULL OR grade IN ('A+', 'A', 'B', 'C', 'D', 'F'));
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  SELECT max_marks INTO v_max FROM public.school_exam_subjects WHERE id = NEW.subject_id;
  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF NEW.obtained_marks IS NOT NULL AND NEW.obtained_marks > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;
  IF NEW.obtained_marks IS NULL AND NEW.grade IS NULL AND NEW.is_absent IS NOT TRUE THEN
    RAISE EXCEPTION 'Enter the marks or the grade, or mark the student absent';
  END IF;
  RETURN NEW;
END;
$function$;


CREATE OR REPLACE FUNCTION public.ensure_class_roll_numbers(p_class_name text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_assigned integer := 0;
  v_used integer[];
  v_next integer := 1;
  v_candidate text;
  v_row record;
BEGIN
  IF NOT (public.is_staff() OR public.is_exam_staff()) THEN
    RAISE EXCEPTION 'Only school staff can assign roll numbers.' USING ERRCODE = '42501';
  END IF;
  IF p_class_name IS NULL OR btrim(p_class_name) = '' THEN
    RETURN 0;
  END IF;
  SELECT coalesce(array_agg(DISTINCT btrim(roll_number)::integer), ARRAY[]::integer[])
    INTO v_used
    FROM public.school_students
   WHERE class_name = p_class_name
     AND roll_number ~ '^[0-9]+$';
  FOR v_row IN
    SELECT id
      FROM public.school_students
     WHERE class_name = p_class_name
       AND status = 'active'
       AND (roll_number IS NULL OR btrim(roll_number) = '')
     ORDER BY full_name, admission_number
  LOOP
    LOOP
      IF NOT (v_next = ANY (v_used)) THEN
        EXIT;
      END IF;
      v_next := v_next + 1;
    END LOOP;
    v_candidate := lpad(v_next::text, 2, '0');
    UPDATE public.school_students SET roll_number = v_candidate WHERE id = v_row.id;
    v_used := array_append(v_used, v_next);
    v_next := v_next + 1;
    v_assigned := v_assigned + 1;
  END LOOP;
  RETURN v_assigned;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ensure_class_roll_numbers(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_class_roll_numbers(text) TO authenticated;


CREATE OR REPLACE FUNCTION public.bulk_assign_roll_numbers(
  p_class_name text,
  p_section_name text,
  p_student_ids uuid[],
  p_start integer
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_assigned integer := 0;
  v_width integer;
  v_offset integer := 0;
  v_id uuid;
BEGIN
  IF NOT (public.is_staff() OR public.is_exam_staff()) THEN
    RAISE EXCEPTION 'Only school staff can assign roll numbers.' USING ERRCODE = '42501';
  END IF;
  IF p_class_name IS NULL OR btrim(p_class_name) = '' THEN
    RAISE EXCEPTION 'Choose a class before numbering.' USING ERRCODE = '22023';
  END IF;
  IF p_start IS NULL OR p_start < 1 OR p_start > 9999 THEN
    RAISE EXCEPTION 'The starting number must be between 1 and 9999.' USING ERRCODE = '22023';
  END IF;
  IF p_student_ids IS NULL OR array_length(p_student_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;
  v_width := greatest(2, length(p_start::text));
  FOREACH v_id IN ARRAY p_student_ids
  LOOP
    UPDATE public.school_students
    SET roll_number = lpad((p_start + v_offset)::text, v_width, '0')
    WHERE id = v_id
      AND class_name = p_class_name
      AND status = 'active'
      AND (p_section_name IS NULL OR btrim(p_section_name) = '' OR section_name = p_section_name);
    IF FOUND THEN
      v_offset := v_offset + 1;
      v_assigned := v_assigned + 1;
    END IF;
  END LOOP;
  RETURN v_assigned;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.bulk_assign_roll_numbers(text, text, uuid[], integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bulk_assign_roll_numbers(text, text, uuid[], integer) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_report_card_remarks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  exam_type_id uuid NOT NULL REFERENCES public.school_exam_types(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  grade text NOT NULL,
  remark text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_report_card_remarks_grade_check CHECK (length(btrim(grade)) BETWEEN 1 AND 3),
  CONSTRAINT school_report_card_remarks_remark_check CHECK (length(btrim(remark)) BETWEEN 3 AND 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_report_card_remarks_key
  ON public.school_report_card_remarks (exam_type_id, student_id);
CREATE INDEX IF NOT EXISTS school_report_card_remarks_student_idx
  ON public.school_report_card_remarks (student_id);
ALTER TABLE public.school_report_card_remarks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_report_card_remarks FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_report_card_remarks TO authenticated;
DROP POLICY IF EXISTS "Staff can read report card remarks" ON public.school_report_card_remarks;
CREATE POLICY "Staff can read report card remarks"
  ON public.school_report_card_remarks FOR SELECT
  TO authenticated USING (public.is_staff());
DROP POLICY IF EXISTS "Exam staff can add report card remarks" ON public.school_report_card_remarks;
CREATE POLICY "Exam staff can add report card remarks"
  ON public.school_report_card_remarks FOR INSERT
  TO authenticated WITH CHECK (public.is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can edit report card remarks" ON public.school_report_card_remarks;
CREATE POLICY "Exam staff can edit report card remarks"
  ON public.school_report_card_remarks FOR UPDATE
  TO authenticated USING (public.is_exam_staff()) WITH CHECK (public.is_exam_staff());
DROP POLICY IF EXISTS "Exam staff can remove report card remarks" ON public.school_report_card_remarks;
CREATE POLICY "Exam staff can remove report card remarks"
  ON public.school_report_card_remarks FOR DELETE
  TO authenticated USING (public.is_exam_staff());


ALTER TABLE public.school_portal_notifications
  ALTER COLUMN student_id DROP NOT NULL;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_portal_notifications'
      AND column_name = 'audience'
  ) THEN
    ALTER TABLE public.school_portal_notifications ADD COLUMN audience text;
  END IF;
END $$;
ALTER TABLE public.school_portal_notifications
  DROP CONSTRAINT IF EXISTS school_portal_notifications_audience_check;
ALTER TABLE public.school_portal_notifications
  ADD CONSTRAINT school_portal_notifications_audience_check
  CHECK (audience IS NULL OR audience IN ('all', 'staff', 'parents', 'students'));
CREATE UNIQUE INDEX IF NOT EXISTS school_portal_notifications_broadcast_day_key
  ON public.school_portal_notifications (notification_type, attendance_date)
  WHERE student_id IS NULL;
GRANT UPDATE (audience) ON public.school_portal_notifications TO authenticated;
DROP POLICY IF EXISTS "Signed-in users can read school-wide notices" ON public.school_portal_notifications;
CREATE POLICY "Signed-in users can read school-wide notices"
ON public.school_portal_notifications FOR SELECT
TO authenticated
USING (student_id IS NULL);
CREATE OR REPLACE FUNCTION public.publish_holiday_notice(
  p_holiday_date date,
  p_title text,
  p_body text,
  p_audience text DEFAULT 'all'
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_audience text := COALESCE(NULLIF(TRIM(p_audience), ''), 'all');
  v_title text := COALESCE(NULLIF(TRIM(p_title), ''), 'School holiday');
  v_body text := COALESCE(NULLIF(TRIM(p_body), ''), 'The school will remain closed.');
  v_inserted integer := 0;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Only school staff can publish a holiday notice.';
  END IF;
  IF p_holiday_date IS NULL THEN
    RAISE EXCEPTION 'A holiday notice needs a date.';
  END IF;
  IF v_audience NOT IN ('all', 'staff', 'parents', 'students') THEN
    RAISE EXCEPTION 'Unknown audience: %', v_audience;
  END IF;
  INSERT INTO public.school_portal_notifications
    (student_id, notification_type, title, body, attendance_date, audience, created_by)
  VALUES
    (NULL, 'holiday', v_title, v_body, p_holiday_date, v_audience, auth.uid())
  ON CONFLICT (notification_type, attendance_date) WHERE student_id IS NULL DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN v_inserted;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.publish_holiday_notice(date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.publish_holiday_notice(date, text, text, text) TO authenticated;
