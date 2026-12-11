/*
# Academic session filtering for fees, attendance, and exams

1. New Columns
- `school_fee_challans.session_id` (uuid, nullable, references school_academic_sessions)
- `school_fee_payments.session_id` (uuid, nullable, references school_academic_sessions)
- `school_attendance.session_id` (uuid, nullable, references school_academic_sessions)
- `school_exam_marks.session_id` (uuid, nullable, references school_academic_sessions)
- `school_exam_subjects.session_id` (uuid, nullable, references school_academic_sessions)
- `school_fee_structures.session_id` (uuid, nullable, references school_academic_sessions)

All nullable so existing rows survive; backfilled to the current session id below.
No ON DELETE CASCADE — deleting a session does not delete its historical data.

2. Backfill
- All existing rows on the six tables get the current session id.
- Uses a sub-select to find the is_current session.

3. Indexes
- One per table on session_id to keep session-scoped queries fast.

4. Security
- No new policies needed: RLS already exists on all six tables and session_id
  is just another filter column covered by existing ownership/staff policies.
- No GRANT changes needed: existing grants already cover all columns.
*/

ALTER TABLE public.school_fee_challans
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_fee_payments
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_attendance
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);
ALTER TABLE public.school_fee_structures
  ADD COLUMN IF NOT EXISTS session_id uuid REFERENCES public.school_academic_sessions(id);

-- Backfill existing rows to the current session.
DO $$
DECLARE
  cur_session uuid;
BEGIN
  SELECT id INTO cur_session FROM public.school_academic_sessions WHERE is_current = true LIMIT 1;
  IF cur_session IS NOT NULL THEN
    UPDATE public.school_fee_challans SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_fee_payments SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_attendance SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_exam_marks SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_exam_subjects SET session_id = cur_session WHERE session_id IS NULL;
    UPDATE public.school_fee_structures SET session_id = cur_session WHERE session_id IS NULL;
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS school_fee_challans_session_idx ON public.school_fee_challans(session_id);
CREATE INDEX IF NOT EXISTS school_fee_payments_session_idx ON public.school_fee_payments(session_id);
CREATE INDEX IF NOT EXISTS school_attendance_session_idx ON public.school_attendance(session_id);
CREATE INDEX IF NOT EXISTS school_exam_marks_session_idx ON public.school_exam_marks(session_id);
CREATE INDEX IF NOT EXISTS school_exam_subjects_session_idx ON public.school_exam_subjects(session_id);
CREATE INDEX IF NOT EXISTS school_fee_structures_session_idx ON public.school_fee_structures(session_id);
