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
