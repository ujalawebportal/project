CREATE TABLE IF NOT EXISTS public.school_staff_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staff_user_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  attendance_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL,
  note text,
  marked_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_staff_attendance_status_check
    CHECK (status IN ('present', 'absent', 'late', 'leave')),
  CONSTRAINT school_staff_attendance_note_check
    CHECK (note IS NULL OR length(note) <= 300)
);

CREATE UNIQUE INDEX IF NOT EXISTS school_staff_attendance_staff_day_key
  ON public.school_staff_attendance (staff_user_id, attendance_date);

CREATE INDEX IF NOT EXISTS school_staff_attendance_day_idx
  ON public.school_staff_attendance (attendance_date);

ALTER TABLE public.school_staff_attendance ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.school_staff_attendance FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_staff_attendance TO authenticated;

DROP POLICY IF EXISTS "school_staff_attendance_select_staff" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_select_staff"
ON public.school_staff_attendance FOR SELECT
TO authenticated
USING (public.is_staff() OR staff_user_id = auth.uid());

DROP POLICY IF EXISTS "school_staff_attendance_insert_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_insert_admin"
ON public.school_staff_attendance FOR INSERT
TO authenticated
WITH CHECK (public.is_admin() AND status IN ('present', 'absent', 'late', 'leave'));

DROP POLICY IF EXISTS "school_staff_attendance_update_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_update_admin"
ON public.school_staff_attendance FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin() AND status IN ('present', 'absent', 'late', 'leave'));

DROP POLICY IF EXISTS "school_staff_attendance_delete_admin" ON public.school_staff_attendance;
CREATE POLICY "school_staff_attendance_delete_admin"
ON public.school_staff_attendance FOR DELETE
TO authenticated
USING (public.is_admin());

COMMENT ON TABLE public.school_staff_attendance IS
  'One daily attendance record per staff login. Written by administrators only; readable by any active staff member.';

COMMENT ON COLUMN public.school_staff_attendance.status IS
  'present, absent, late or leave. A late arrival still counts as a day in school; leave is approved absence.';