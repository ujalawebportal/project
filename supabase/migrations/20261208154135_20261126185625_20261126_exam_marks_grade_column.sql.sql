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
