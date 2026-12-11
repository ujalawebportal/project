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
