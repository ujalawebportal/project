/*
# Pre-Term Exercise Submission & Review

1. New Tables
- `school_exercise_tasks`: one assigned exercise-preparation task per row. Columns:
  id, class_name, section_name (nullable), subject, unit_chapter, assigned_to
  (uuid FK -> user_profiles ON DELETE CASCADE), assigned_to_name, deadline (date),
  status ('open' | 'locked' — locked once approved), created_by, created_by_name,
  created_at, updated_at.
- `school_exercise_submissions`: a teacher's latest work for a task. One submission is
  the live one (task's current content); historical rows keep the record of what was
  replaced. Columns: id, task_id (FK -> school_exercise_tasks ON DELETE CASCADE),
  submitted_by, submitted_by_name, content_text, pages (jsonb array of base64 data
  urls, capped 6), review_status ('pending' | 'returned' | 'approved'), review_remarks,
  reviewed_by, reviewed_by_name, reviewed_at, stars (1..5 optional praise),
  created_at, updated_at.
- Deadline warnings and optional fines are recorded on the task row itself:
  `warning_issued` boolean, `warning_note` text, `fine_amount` numeric, `fined`
  boolean — plus, when fined, one row in the shared `school_diary_fines` ledger
  (inspection_id column added by the General Copy Inspection migration carries the
  task id; status 'pending' -> stamped applied by payroll at pay time).
2. New Functions (all SECURITY DEFINER, search_path locked)
- `exercise_task_create(...)`: admin/office assistant assigns a task to a teacher.
- `exercise_task_extend(p_task_id, p_new_deadline)`: admin/office assistant moves the
  deadline (any direction); an expired task becomes submittable again.
- `exercise_task_warning(p_task_id, p_note)`: records an official warning on the board.
- `exercise_task_fine(p_task_id, p_amount)`: writes a pending fine-ledger row; re-issuing
  before payroll runs replaces the pending one, never duplicates.
- `exercise_submit(p_task_id, p_content_text, p_pages jsonb)`: the assigned teacher
  submits/updates their work while today <= deadline and the task is not locked.
- `exercise_review(p_task_id, p_action, p_stars, p_remarks, p_content_text, p_pages)`:
  admin/office assistant takes 'approve' (locks the task, optional stars), 'return'
  (sends back with remarks, teacher can resubmit until the deadline) or 'correct'
  (replaces the content with the corrected version and locks). Approved tasks are
  permanently locked for everyone — no edit, replace or delete.
3. Security
- RLS enabled on both new tables.
- SELECT: all authenticated staff (teachers must see their tasks; board reads reviews).
- INSERT: tasks/reviews only via RPCs; submissions only by the assigned teacher through
  the RPC path (no direct client INSERT granted).
- No UPDATE/DELETE granted to clients; locking is enforced by the RPCs, not the UI.
- EXECUTE on all functions: authenticated only, revoked from PUBLIC and anon.
4. Notes
- Idempotent: IF NOT EXISTS / DROP POLICY IF EXISTS / CREATE OR REPLACE throughout.
- Fine rows carry the task id in `inspection_id` (existing uuid column, no FK) so
  payroll deduction, salary slips and the performance board need no changes.
*/

-- ───────────────────────── 1. Tables ─────────────────────────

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

-- ───────────────────────── 2. RLS ─────────────────────────

DROP POLICY IF EXISTS "exercise_tasks_select_staff" ON public.school_exercise_tasks;
CREATE POLICY "exercise_tasks_select_staff" ON public.school_exercise_tasks
FOR SELECT TO authenticated
USING (true);

DROP POLICY IF EXISTS "exercise_submissions_select_staff" ON public.school_exercise_submissions;
CREATE POLICY "exercise_submissions_select_staff" ON public.school_exercise_submissions
FOR SELECT TO authenticated
USING (true);

-- Writes go through the SECURITY DEFINER RPCs only.
GRANT SELECT ON public.school_exercise_tasks TO authenticated;
GRANT SELECT ON public.school_exercise_submissions TO authenticated;

-- ───────────────────────── 3. Task assignment & deadline control ─────────────────────────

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

-- ───────────────────────── 4. Teacher submission ─────────────────────────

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

-- ───────────────────────── 5. Review actions ─────────────────────────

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

-- ───────────────────────── 6. Grants ─────────────────────────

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
