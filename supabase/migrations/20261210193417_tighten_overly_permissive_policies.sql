-- Admission dropdown options: only signed-in staff may change them.
DROP POLICY IF EXISTS "anon_insert_admission_options" ON public.school_admission_options;
DROP POLICY IF EXISTS "anon_update_admission_options" ON public.school_admission_options;
DROP POLICY IF EXISTS "anon_delete_admission_options" ON public.school_admission_options;
DROP POLICY IF EXISTS "staff_insert_admission_options" ON public.school_admission_options;
DROP POLICY IF EXISTS "staff_update_admission_options" ON public.school_admission_options;
DROP POLICY IF EXISTS "staff_delete_admission_options" ON public.school_admission_options;
CREATE POLICY "staff_insert_admission_options"
ON public.school_admission_options FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
CREATE POLICY "staff_update_admission_options"
ON public.school_admission_options FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());
CREATE POLICY "staff_delete_admission_options"
ON public.school_admission_options FOR DELETE
TO authenticated
USING (public.is_staff());

-- Saved "other information" notes: only signed-in staff may change them.
DROP POLICY IF EXISTS "anon_insert_other_information" ON public.school_other_information;
DROP POLICY IF EXISTS "anon_update_other_information" ON public.school_other_information;
DROP POLICY IF EXISTS "anon_delete_other_information" ON public.school_other_information;
DROP POLICY IF EXISTS "staff_insert_other_information" ON public.school_other_information;
DROP POLICY IF EXISTS "staff_update_other_information" ON public.school_other_information;
DROP POLICY IF EXISTS "staff_delete_other_information" ON public.school_other_information;
CREATE POLICY "staff_insert_other_information"
ON public.school_other_information FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
CREATE POLICY "staff_update_other_information"
ON public.school_other_information FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());
CREATE POLICY "staff_delete_other_information"
ON public.school_other_information FOR DELETE
TO authenticated
USING (public.is_staff());

-- Student notices and syllabus tracking: staff writes only.
DROP POLICY IF EXISTS "School workspace can send student notices" ON public.school_student_notices;
CREATE POLICY "School workspace can send student notices"
ON public.school_student_notices FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());

DROP POLICY IF EXISTS "syllabus_insert" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_insert"
ON public.school_syllabus_progress FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());

DROP POLICY IF EXISTS "syllabus_update" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_update"
ON public.school_syllabus_progress FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());

-- Half-day leave / gate pass requests: staff submits them.
DROP POLICY IF EXISTS "staff_insert_half_day_leaves" ON public.school_half_day_leaves;
CREATE POLICY "staff_insert_half_day_leaves"
ON public.school_half_day_leaves FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());