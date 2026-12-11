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
