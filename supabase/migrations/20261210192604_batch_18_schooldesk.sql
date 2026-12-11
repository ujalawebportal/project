CREATE TABLE IF NOT EXISTS public.school_class_names (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL UNIQUE,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.school_section_names (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  section_name text NOT NULL UNIQUE,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_class_names ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_section_names ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_names TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_section_names TO authenticated;
DROP POLICY IF EXISTS "Staff can read class names" ON public.school_class_names;
CREATE POLICY "Staff can read class names"
ON public.school_class_names FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Admins can add class names" ON public.school_class_names;
CREATE POLICY "Admins can add class names"
ON public.school_class_names FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can update class names" ON public.school_class_names;
CREATE POLICY "Admins can update class names"
ON public.school_class_names FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can delete class names" ON public.school_class_names;
CREATE POLICY "Admins can delete class names"
ON public.school_class_names FOR DELETE
TO authenticated
USING (public.is_admin());
DROP POLICY IF EXISTS "Staff can read section names" ON public.school_section_names;
CREATE POLICY "Staff can read section names"
ON public.school_section_names FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "Admins can add section names" ON public.school_section_names;
CREATE POLICY "Admins can add section names"
ON public.school_section_names FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can update section names" ON public.school_section_names;
CREATE POLICY "Admins can update section names"
ON public.school_section_names FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins can delete section names" ON public.school_section_names;
CREATE POLICY "Admins can delete section names"
ON public.school_section_names FOR DELETE
TO authenticated
USING (public.is_admin());
INSERT INTO public.school_class_names (class_name, sort_order)
SELECT 'Class ' || number, number
FROM generate_series(1, 10) AS number
ON CONFLICT (class_name) DO NOTHING;
INSERT INTO public.school_section_names (section_name, sort_order)
SELECT t.name, t.position::integer
FROM unnest(ARRAY['A', 'B', 'C', 'D']) WITH ORDINALITY AS t(name, position)
ON CONFLICT (section_name) DO NOTHING;
INSERT INTO public.school_class_names (class_name, sort_order)
SELECT DISTINCT btrim(name), 1000 + row_number() OVER (ORDER BY btrim(name))
FROM (
  SELECT class_name AS name FROM public.school_students WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT admitted_in_class FROM public.school_students WHERE nullif(btrim(coalesce(admitted_in_class, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_sections WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_staff_subject_assignments WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_timetables WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_exam_subjects WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT class_name FROM public.school_fee_structures WHERE nullif(btrim(coalesce(class_name, '')), '') IS NOT NULL
) AS used
ON CONFLICT (class_name) DO NOTHING;
INSERT INTO public.school_section_names (section_name, sort_order)
SELECT DISTINCT btrim(name), 1000 + row_number() OVER (ORDER BY btrim(name))
FROM (
  SELECT section_name AS name FROM public.school_students WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT section_name FROM public.school_sections WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
  UNION ALL
  SELECT section_name FROM public.school_timetables WHERE nullif(btrim(coalesce(section_name, '')), '') IS NOT NULL
) AS used
ON CONFLICT (section_name) DO NOTHING;
CREATE OR REPLACE FUNCTION public.school_class_usage()
RETURNS TABLE (class_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT name,
         (SELECT count(*) FROM public.school_students s
           WHERE btrim(coalesce(s.class_name, '')) = name
              OR btrim(coalesce(s.admitted_in_class, '')) = name
              OR btrim(coalesce(s.leaving_class, '')) = name),
         (SELECT count(*) FROM public.school_sections x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_staff_subject_assignments x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_timetables x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_exam_subjects x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_fee_structures x WHERE btrim(coalesce(x.class_name, '')) = name)
       + (SELECT count(*) FROM public.school_homework x WHERE btrim(coalesce(x.class_name, '')) = name)
  FROM (
    SELECT btrim(class_name) AS name FROM public.school_class_names
  ) AS names;
$$;
CREATE OR REPLACE FUNCTION public.school_section_usage()
RETURNS TABLE (section_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT name,
         (SELECT count(*) FROM public.school_students s
           WHERE btrim(coalesce(s.section_name, '')) = name),
         (SELECT count(*) FROM public.school_sections x WHERE btrim(coalesce(x.section_name, '')) = name)
       + (SELECT count(*) FROM public.school_timetables x WHERE btrim(coalesce(x.section_name, '')) = name)
       + (SELECT count(*) FROM public.school_homework x WHERE btrim(coalesce(x.section_name, '')) = name)
  FROM (
    SELECT btrim(section_name) AS name FROM public.school_section_names
  ) AS names;
$$;
REVOKE ALL ON FUNCTION public.school_class_usage() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.school_section_usage() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.school_class_usage() TO authenticated;
GRANT EXECUTE ON FUNCTION public.school_section_usage() TO authenticated;
CREATE OR REPLACE FUNCTION public.rename_school_class(p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename classes';
  END IF;
  IF v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the class name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('class_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_from) THEN
    RAISE EXCEPTION 'That class is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_to AND btrim(class_name) <> v_from) THEN
    RAISE EXCEPTION 'A class with that name already exists';
  END IF;
  UPDATE public.school_students SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_students SET admitted_in_class = v_to WHERE btrim(coalesce(admitted_in_class, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_students SET leaving_class = v_to WHERE btrim(coalesce(leaving_class, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_sections SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_staff_subject_assignments SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_timetables SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_exam_subjects SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_exam_marks SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_structures SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_challans SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework_alerts SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_absentee_queue SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_sms_log SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_class_off_days SET class_name = v_to WHERE btrim(coalesce(class_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_class_names SET class_name = v_to WHERE btrim(class_name) = v_from;
  RETURN jsonb_build_object('class_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;
CREATE OR REPLACE FUNCTION public.rename_school_section(p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename sections';
  END IF;
  IF v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('section_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_section_names WHERE btrim(section_name) = v_from) THEN
    RAISE EXCEPTION 'That section is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_section_names WHERE btrim(section_name) = v_to AND btrim(section_name) <> v_from) THEN
    RAISE EXCEPTION 'A section with that name already exists';
  END IF;
  UPDATE public.school_students SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_sections SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_timetables SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework_alerts SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_absentee_queue SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_sms_log SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_challans SET section_name = v_to WHERE btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_section_names SET section_name = v_to WHERE btrim(section_name) = v_from;
  RETURN jsonb_build_object('section_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;
CREATE OR REPLACE FUNCTION public.set_school_class_order(p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder classes';
  END IF;
  UPDATE public.school_class_names c
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(c.class_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('updated', v_count);
END;
$$;
CREATE OR REPLACE FUNCTION public.set_school_section_order(p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder sections';
  END IF;
  UPDATE public.school_section_names s
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(s.section_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('updated', v_count);
END;
$$;
REVOKE EXECUTE ON FUNCTION public.rename_school_class(text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rename_school_section(text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_school_class_order(text[]) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.set_school_section_order(text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_school_class(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rename_school_section(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_school_class_order(text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_school_section_order(text[]) TO authenticated;


ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS body text;
ALTER TABLE public.school_staff_certificates
  DROP CONSTRAINT IF EXISTS school_staff_certificates_certificate_type_check;
ALTER TABLE public.school_staff_certificates
  ADD CONSTRAINT school_staff_certificates_certificate_type_check
  CHECK (certificate_type = ANY (ARRAY[
    'experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other'
  ]));
CREATE UNIQUE INDEX IF NOT EXISTS school_staff_certificates_reference_no_key
  ON public.school_staff_certificates (reference_no);
CREATE OR REPLACE FUNCTION public.next_staff_certificate_reference(p_year int DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_year int := COALESCE(p_year, EXTRACT(YEAR FROM CURRENT_DATE)::int);
  v_prefix text := 'TUS-CERT-' || v_year::text || '-';
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
    INTO v_next
  FROM public.school_staff_certificates
  WHERE reference_no ~ ('^' || v_prefix || '[0-9]+$');
  RETURN v_prefix || lpad(v_next::text, 3, '0');
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_issue_staff_certificate(
  p_staff_user_id uuid,
  p_certificate_type text,
  p_purpose text,
  p_reference_no text,
  p_issued_on date,
  p_remarks text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_staff_certificates;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'experience');
  v_person public.user_profiles;
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_reference text := nullif(btrim(coalesce(p_reference_no, '')), '');
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT * INTO v_person FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_person.id IS NULL THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF v_type NOT IN ('experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other') THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_remarks IS NULL OR btrim(p_remarks) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- The reference number is taken here rather than on the screen, so two certificates
  -- issued at the same moment are numbered one after the other. The lock is held until
  -- the transaction ends.
  IF v_reference IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_staff_certificate_reference'));
    SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
    FROM public.school_staff_certificates
    WHERE reference_no ~ ('^TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-[0-9]+$');
    v_reference := 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-' || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_staff_certificates
    (staff_user_id, certificate_type, purpose, reference_no, issued_on, body, issued_by)
  VALUES
    (p_staff_user_id, v_type, nullif(btrim(coalesce(p_purpose, '')), ''),
     v_reference, v_issued_on, btrim(p_remarks), auth.uid())
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row)
  || jsonb_build_object(
    'staff_name', v_person.full_name,
    'staff_role', v_person.role,
    'staff_username', v_person.username,
    'mobile_number', v_person.mobile_number
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.next_staff_certificate_reference(int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.next_staff_certificate_reference(int) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) TO authenticated;


ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_name text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_code text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_role text;
ALTER TABLE public.school_staff_certificates
  ADD COLUMN IF NOT EXISTS staff_photo_url text;
ALTER TABLE public.school_staff_certificates
  ALTER COLUMN staff_user_id DROP NOT NULL;
ALTER TABLE public.school_staff_certificates
  DROP CONSTRAINT IF EXISTS school_staff_certificates_staff_user_id_fkey;
ALTER TABLE public.school_staff_certificates
  ADD CONSTRAINT school_staff_certificates_staff_user_id_fkey
  FOREIGN KEY (staff_user_id) REFERENCES public.user_profiles(id) ON DELETE SET NULL;
CREATE OR REPLACE FUNCTION public.admin_issue_staff_certificate(
  p_staff_user_id uuid,
  p_certificate_type text,
  p_purpose text,
  p_reference_no text,
  p_issued_on date,
  p_remarks text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_staff_certificates;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'experience');
  v_person public.user_profiles;
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_reference text := nullif(btrim(coalesce(p_reference_no, '')), '');
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue staff certificates';
  END IF;
  SELECT * INTO v_person FROM public.user_profiles WHERE id = p_staff_user_id;
  IF v_person.id IS NULL THEN
    RAISE EXCEPTION 'That staff member could not be found';
  END IF;
  IF v_type NOT IN ('experience', 'salary', 'employment', 'character', 'no_objection', 'appreciation', 'other') THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_remarks IS NULL OR btrim(p_remarks) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- The reference number is taken here rather than on the screen, so two certificates
  -- issued at the same moment are numbered one after the other. The lock is held until
  -- the transaction ends.
  IF v_reference IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_staff_certificate_reference'));
    SELECT COALESCE(MAX((regexp_match(reference_no, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
    FROM public.school_staff_certificates
    WHERE reference_no ~ ('^TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-[0-9]+$');
    v_reference := 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-' || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_staff_certificates
    (staff_user_id, certificate_type, purpose, reference_no, issued_on, body, issued_by,
     staff_name, staff_code, staff_role, staff_photo_url)
  VALUES
    (p_staff_user_id, v_type, nullif(btrim(coalesce(p_purpose, '')), ''),
     v_reference, v_issued_on, btrim(p_remarks), auth.uid(),
     v_person.full_name, v_person.staff_code, v_person.role, v_person.photo_url)
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row)
  || jsonb_build_object(
    'staff_name', v_person.full_name,
    'staff_role', v_person.role,
    'staff_username', v_person.username,
    'mobile_number', v_person.mobile_number
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_staff_certificate(uuid, text, text, text, date, text) TO authenticated;


DROP POLICY IF EXISTS "Admins and owners can read staff certificates" ON public.school_staff_certificates;
DROP POLICY IF EXISTS "Administrators can read staff certificates" ON public.school_staff_certificates;
CREATE POLICY "Administrators can read staff certificates"
ON public.school_staff_certificates FOR SELECT
TO authenticated
USING (public.can_manage_users());
DROP POLICY IF EXISTS "Administrators can remove staff certificates" ON public.school_staff_certificates;
CREATE POLICY "Administrators can remove staff certificates"
ON public.school_staff_certificates FOR DELETE
TO authenticated
USING (public.can_manage_users());
REVOKE INSERT, UPDATE, TRUNCATE, REFERENCES, TRIGGER ON public.school_staff_certificates FROM authenticated;
GRANT SELECT, DELETE ON public.school_staff_certificates TO authenticated;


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