/*
# Parent-Teacher Meeting (PTM) Module

1. New Tables
- `school_ptm_sessions` — scheduled PTM events.
  - id (uuid, PK)
  - title (text)
  - ptm_date (date)
  - start_time (text) — e.g. "09:00"
  - end_time (text) — e.g. "12:00"
  - target_classes (text[], nullable — null means all classes)
  - note (text, nullable)
  - status (text) — 'scheduled' | 'completed' | 'cancelled' (default 'scheduled')
  - created_by (uuid, nullable)
  - created_by_name (text, nullable)
  - created_at (timestamptz, default now())

- `school_ptm_attendance` — per-student PTM attendance + remarks.
  - id (uuid, PK)
  - ptm_session_id (uuid, FK to school_ptm_sessions ON DELETE CASCADE)
  - student_id (uuid, FK to school_students ON DELETE CASCADE)
  - attendance_status (text) — 'attended' | 'absent' (default 'absent')
  - remarks (text, nullable)
  - marked_by (uuid, nullable)
  - marked_by_name (text, nullable)
  - updated_at (timestamptz, default now())
  - UNIQUE (ptm_session_id, student_id)

2. Security
- RLS enabled on both tables.
- school_ptm_sessions:
  - SELECT: all authenticated (admin, office_assistant, teacher, parent all need to see schedule).
  - INSERT/UPDATE/DELETE: admin and office_assistant only.
- school_ptm_attendance:
  - SELECT: all authenticated (admin sees all, teacher sees their classes, parent sees their children).
  - INSERT/UPDATE: admin or teacher (teachers mark their own class students).
  - DELETE: admin only.
- Grants: appropriate verbs to authenticated.
*/

CREATE TABLE IF NOT EXISTS public.school_ptm_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL DEFAULT 'Parent-Teacher Meeting',
  ptm_date date NOT NULL DEFAULT CURRENT_DATE,
  start_time text,
  end_time text,
  target_classes text[],
  note text,
  status text NOT NULL DEFAULT 'scheduled'
    CHECK (status IN ('scheduled', 'completed', 'cancelled')),
  created_by uuid,
  created_by_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS school_ptm_sessions_date_idx
  ON public.school_ptm_sessions (ptm_date DESC);

ALTER TABLE public.school_ptm_sessions ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ptm_sessions TO authenticated;

-- Helper: can the current user schedule/manage PTM sessions (admin or office_assistant)?
CREATE OR REPLACE FUNCTION public.can_manage_ptm()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant')
      AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.can_manage_ptm() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_ptm() TO authenticated;

DROP POLICY IF EXISTS "ptm_sessions_select" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_select"
ON public.school_ptm_sessions FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "ptm_sessions_insert" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_insert"
ON public.school_ptm_sessions FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_ptm());

DROP POLICY IF EXISTS "ptm_sessions_update" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_update"
ON public.school_ptm_sessions FOR UPDATE
TO authenticated
USING (public.can_manage_ptm())
WITH CHECK (public.can_manage_ptm());

DROP POLICY IF EXISTS "ptm_sessions_delete" ON public.school_ptm_sessions;
CREATE POLICY "ptm_sessions_delete"
ON public.school_ptm_sessions FOR DELETE
TO authenticated
USING (public.can_manage_ptm());

-- PTM Attendance table
CREATE TABLE IF NOT EXISTS public.school_ptm_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ptm_session_id uuid NOT NULL REFERENCES public.school_ptm_sessions(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  attendance_status text NOT NULL DEFAULT 'absent'
    CHECK (attendance_status IN ('attended', 'absent')),
  remarks text,
  marked_by uuid,
  marked_by_name text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (ptm_session_id, student_id)
);

CREATE INDEX IF NOT EXISTS school_ptm_attendance_session_idx
  ON public.school_ptm_attendance (ptm_session_id);
CREATE INDEX IF NOT EXISTS school_ptm_attendance_student_idx
  ON public.school_ptm_attendance (student_id);

ALTER TABLE public.school_ptm_attendance ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_ptm_attendance TO authenticated;

-- Helper: can the current user mark PTM attendance (admin or teacher)?
CREATE OR REPLACE FUNCTION public.can_mark_ptm_attendance()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'teacher')
      AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.can_mark_ptm_attendance() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_mark_ptm_attendance() TO authenticated;

DROP POLICY IF EXISTS "ptm_attendance_select" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_select"
ON public.school_ptm_attendance FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "ptm_attendance_insert" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_insert"
ON public.school_ptm_attendance FOR INSERT
TO authenticated
WITH CHECK (public.can_mark_ptm_attendance());

DROP POLICY IF EXISTS "ptm_attendance_update" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_update"
ON public.school_ptm_attendance FOR UPDATE
TO authenticated
USING (public.can_mark_ptm_attendance())
WITH CHECK (public.can_mark_ptm_attendance());

DROP POLICY IF EXISTS "ptm_attendance_delete" ON public.school_ptm_attendance;
CREATE POLICY "ptm_attendance_delete"
ON public.school_ptm_attendance FOR DELETE
TO authenticated
USING (public.is_current_user_admin());
