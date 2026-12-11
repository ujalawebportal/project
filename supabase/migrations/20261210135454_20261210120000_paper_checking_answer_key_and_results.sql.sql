/*
# Paper Checking: stored answer keys + checked result records

1. Plain-English summary
- Every saved question paper can now carry a structured answer key (question number,
  type, correct answer / rubric, max marks) so the School Assistant can check a solved
  answer sheet against it.
- Each completed check is saved as its own record (which paper, which student, the
  per-question result table, the total score, who checked it and through which mode:
  Gemini Vision or the built-in offline checklist) so a Physical Paper Summary slip can
  be reproduced later.
- Marks from a check can be upserted into the Examination module the same way the
  existing marks entry screen saves them (unique per student + subject).

2. New tables
- `school_paper_check_results`
  - `id` uuid primary key (default gen_random_uuid)
  - `paper_id` uuid → school_question_papers (cascade on paper delete)
  - `student_id` uuid → school_students (cascade on student delete)
  - `exam_type_id` uuid nullable → school_exam_types
  - `subject_id` uuid nullable → school_exam_subjects
  - `class_name` text (the student's class at check time)
  - `check_ref` text NOT NULL, unique — e.g. CHK-20261210-4F2A (printed on the slip)
  - `mode` text: 'ai' (Gemini Vision) or 'offline' (built-in checklist)
  - `total_score` numeric(6,2) not null default 0
  - `total_max` numeric(6,2) not null default 0
  - `results` jsonb — the question-by-question table (q_no, type, student_answer,
    status, marks_obtained, max_marks, remark)
  - `checked_by` uuid default auth.uid(), `checked_by_name` text, `checked_by_role` text
  - `created_at` timestamptz
  - Constraints: mode in ('ai','offline'), non-negative scores, scores <= 1000.

3. Modified tables
- `school_question_papers`: new `answer_key` jsonb column (nullable), holding the
  structured key: [{ q_no, qtype ('mcq'|'short'|'long'), answer, rubric, max_marks }].
  No existing column is touched.

4. Security
- RLS enabled on the new table.
- Policies scoped `TO authenticated` using the existing `is_staff()` helper, so only
  signed-in staff (admin, teacher, office_assistant, accountant, support_staff rows)
  can read, and only admin / teacher / office_assistant can insert or delete. The
  accountants and support staff get read access only through is_staff(); the UI never
  shows them the tool, and inserts are blocked server-side for them.
- Grants: SELECT for all staff-role reachability (matching is_staff()); INSERT for the
  three checking roles. Updates are deliberately not granted — a saved check is final;
  deleting is allowed so a mistaken run can be removed by the checker.
- No changes to exam marks policies: saving marks reuses the existing
  `school_exam_marks` INSERT/UPDATE policies (is_exam_staff = admin + teacher) through
  the normal client upsert, exactly like the marks entry screen.
*/

-- ---------------------------------------------------------------------------
-- Answer key column on saved papers
-- ---------------------------------------------------------------------------

ALTER TABLE public.school_question_papers
  ADD COLUMN IF NOT EXISTS answer_key jsonb;

-- ---------------------------------------------------------------------------
-- Checked paper results
-- ---------------------------------------------------------------------------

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

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------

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
