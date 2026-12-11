ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_split boolean NOT NULL DEFAULT false;
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_a_max numeric(6,2) NOT NULL DEFAULT 50;
ALTER TABLE public.school_exam_subjects
  ADD COLUMN IF NOT EXISTS paper_b_max numeric(6,2) NOT NULL DEFAULT 50;

ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS paper_a_marks numeric(6,2);
ALTER TABLE public.school_exam_marks
  ADD COLUMN IF NOT EXISTS paper_b_marks numeric(6,2);

ALTER TABLE public.school_exam_subjects DROP CONSTRAINT IF EXISTS school_exam_subjects_paper_max_check;
ALTER TABLE public.school_exam_subjects
  ADD CONSTRAINT school_exam_subjects_paper_max_check
    CHECK (paper_a_max > 0 AND paper_b_max > 0);

CREATE OR REPLACE FUNCTION public.school_exam_marks_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_max numeric;
  v_split boolean;
  v_a_max numeric;
  v_b_max numeric;
BEGIN
  SELECT max_marks, paper_split, paper_a_max, paper_b_max
    INTO v_max, v_split, v_a_max, v_b_max
  FROM public.school_exam_subjects
  WHERE id = NEW.subject_id;

  IF v_max IS NULL THEN
    RAISE EXCEPTION 'That subject does not exist for this exam';
  END IF;

  IF NEW.obtained_marks IS NOT NULL AND NEW.obtained_marks > v_max THEN
    RAISE EXCEPTION 'Marks cannot be more than the subject total of %', v_max;
  END IF;

  IF v_split THEN
    IF NEW.paper_a_marks IS NOT NULL AND NEW.paper_a_marks > v_a_max THEN
      RAISE EXCEPTION 'Paper A marks cannot be more than the Paper A total of %', v_a_max;
    END IF;
    IF NEW.paper_b_marks IS NOT NULL AND NEW.paper_b_marks > v_b_max THEN
      RAISE EXCEPTION 'Paper B marks cannot be more than the Paper B total of %', v_b_max;
    END IF;
  END IF;

  IF NEW.obtained_marks IS NULL AND NEW.is_absent IS NOT TRUE THEN
    RAISE EXCEPTION 'Enter the marks or mark the student absent';
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.school_exam_marks_validate() FROM PUBLIC, anon, authenticated;
