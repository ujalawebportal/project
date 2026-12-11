/*
# Paper checking helper functions

1. Plain-English summary
- Adds the server-side helpers the new "Check Paper" workflow uses. The question paper
  vault deliberately hides papers between staff members, so the checker reads papers
  through a SECURITY DEFINER function instead of widening the table policy.
- Saving a check's marks into the Examination module also goes through a SECURITY
  DEFINER function, because the existing marks table policies only admit admin and
  teacher, while paper checking is also given to the office assistant.

2. New functions
- `checkpaper_is_checker()` — true for an active profile whose role is admin, teacher
  or office_assistant. Used by the two functions below.
- `checkpaper_list_papers()` — returns the vault papers (id, title, subject, class,
  time allowed, total marks, sections, answer_key, status, author) for the three
  checking roles. Sealed papers are hidden from everyone but the administrator,
  matching the vault rule that a sealed paper stays with the Principal.
- `papervault_update_answer_key(p_id, p_answer_key)` — owner edit of just the answer
  key column, under the same rule as the existing paper edit (own paper, not sealed).
- `checkpaper_save_exam_marks(p_exam_type_id, p_subject_id, p_student_id,
  p_class_name, p_obtained, p_session_id)` — upserts one row into
  school_exam_marks for the checked total. Validates the figure against the subject's
  maximum, mirroring the marks-entry trigger. Restricted to the three checking roles.

3. Security changes
- All four functions: EXECUTE revoked from PUBLIC and anon, granted to authenticated.
  Role checks happen inside the functions, so a parent, student, accountant or support
  staff account gets an exception, never the data.
- No table policies or grants are changed.
*/

CREATE OR REPLACE FUNCTION public.checkpaper_is_checker()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher', 'office_assistant')
      AND status = 'active'
  );
$function$;

CREATE OR REPLACE FUNCTION public.checkpaper_list_papers()
RETURNS TABLE (
  id uuid,
  title text,
  subject text,
  class_name text,
  time_allowed text,
  total_marks text,
  sections jsonb,
  answer_key jsonb,
  status text,
  created_by_name text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT p.id, p.title, p.subject, p.class_name, p.time_allowed, p.total_marks,
         p.sections, p.answer_key, p.status, p.created_by_name
  FROM public.school_question_papers p
  WHERE public.checkpaper_is_checker()
    AND (
      p.status <> 'sealed'
      OR EXISTS (
        SELECT 1 FROM public.user_profiles up
        WHERE up.id = auth.uid() AND up.role = 'admin'
      )
    )
  ORDER BY p.updated_at DESC;
$function$;

CREATE OR REPLACE FUNCTION public.papervault_update_answer_key(p_id uuid, p_answer_key jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
BEGIN
  IF NOT public.checkpaper_is_checker() THEN
    RAISE EXCEPTION 'not allowed';
  END IF;
  UPDATE public.school_question_papers
  SET answer_key = p_answer_key, updated_at = now()
  WHERE id = p_id
    AND created_by = auth.uid()
    AND status <> 'sealed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'paper not found, or you may not edit it';
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.checkpaper_save_exam_marks(
  p_exam_type_id uuid,
  p_subject_id uuid,
  p_student_id uuid,
  p_class_name text,
  p_obtained numeric,
  p_session_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_max numeric;
BEGIN
  IF NOT public.checkpaper_is_checker() THEN
    RAISE EXCEPTION 'Paper checking marks can be saved by the administrator, a teacher or the office assistant only.';
  END IF;
  IF p_obtained IS NULL OR p_obtained < 0 THEN
    RAISE EXCEPTION 'Marks must be a number of zero or more.';
  END IF;

  SELECT s.max_marks INTO v_max
  FROM public.school_exam_subjects s
  WHERE s.id = p_subject_id AND s.exam_type_id = p_exam_type_id;

  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;
  IF p_obtained > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;

  INSERT INTO public.school_exam_marks
    (exam_type_id, student_id, subject_id, class_name, obtained_marks, is_absent, entered_by, session_id, updated_at)
  VALUES
    (p_exam_type_id, p_student_id, p_subject_id, p_class_name, p_obtained, false, auth.uid(), p_session_id, now())
  ON CONFLICT (student_id, subject_id) DO UPDATE
  SET obtained_marks = EXCLUDED.obtained_marks,
      is_absent = false,
      class_name = EXCLUDED.class_name,
      entered_by = EXCLUDED.entered_by,
      session_id = COALESCE(EXCLUDED.session_id, school_exam_marks.session_id),
      updated_at = now();
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.checkpaper_is_checker() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.checkpaper_list_papers() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.papervault_update_answer_key(uuid, jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.checkpaper_save_exam_marks(uuid, uuid, uuid, text, numeric, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.checkpaper_is_checker() TO authenticated;
GRANT EXECUTE ON FUNCTION public.checkpaper_list_papers() TO authenticated;
GRANT EXECUTE ON FUNCTION public.papervault_update_answer_key(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.checkpaper_save_exam_marks(uuid, uuid, uuid, text, numeric, uuid) TO authenticated;
