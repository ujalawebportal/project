/*
# Staff & Teachers Meeting Module

## Purpose
A dedicated module for scheduling staff meetings (in-person or online live audio/video),
recording meeting minutes, tracking staff attendance, and assigning follow-up tasks to
teachers. Teachers see upcoming meetings and their assigned tasks on their dashboard.

## New Tables

### 1. `school_staff_meetings`
- `id` (uuid, PK)
- `title` (text) — meeting title
- `meeting_date` (date) — when the meeting is scheduled
- `start_time` (text) — e.g. "10:00"
- `mode` (text) — 'in_person' or 'online'
- `room_id` (text) — generated room ID for online meetings (reuses Jitsi pattern)
- `status` (text) — 'scheduled' | 'live' | 'ended' | 'cancelled'
- `minutes` (text) — meeting minutes / key points, editable during/after
- `created_by` (uuid, FK auth.users) — admin who scheduled it
- `created_by_name` (text) — display name
- `created_at`, `updated_at` (timestamptz)

### 2. `school_staff_meeting_attendance`
- `id` (uuid, PK)
- `meeting_id` (uuid, FK school_staff_meetings CASCADE)
- `staff_user_id` (uuid, FK auth.users) — the teacher/staff member
- `staff_name` (text) — display name
- `status` (text) — 'present' | 'late' | 'absent'
- `marked_at` (timestamptz)
- Unique on (meeting_id, staff_user_id)

### 3. `school_staff_tasks`
- `id` (uuid, PK)
- `meeting_id` (uuid, FK school_staff_meetings CASCADE, nullable — tasks can be standalone)
- `assigned_to` (uuid, FK auth.users) — the teacher
- `assigned_to_name` (text) — display name
- `description` (text) — task description
- `due_date` (date) — when the task is due
- `status` (text) — 'pending' | 'completed'
- `completed_at` (timestamptz, nullable)
- `assigned_by` (uuid, FK auth.users) — admin/office assistant
- `assigned_by_name` (text)
- `created_at` (timestamptz)

## Security
- RLS enabled on all three tables.
- SELECT granted to authenticated (all workspace users can see meetings).
- INSERT/UPDATE/DELETE: admin and office_assistant can manage meetings, attendance, and tasks.
- Teachers can UPDATE their own task status (mark completed) but cannot create/delete tasks.
- Helper function `can_manage_staff_meetings()` checks role IN ('admin', 'office_assistant').
- 4 separate policies per CRUD verb per table.
*/

-- 1. Staff Meetings table
CREATE TABLE IF NOT EXISTS public.school_staff_meetings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  meeting_date date NOT NULL,
  start_time text NOT NULL DEFAULT '10:00',
  mode text NOT NULL DEFAULT 'in_person' CHECK (mode IN ('in_person', 'online')),
  room_id text,
  status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'live', 'ended', 'cancelled')),
  minutes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.school_staff_meetings ENABLE ROW LEVEL SECURITY;

-- Helper: admin or office_assistant
CREATE OR REPLACE FUNCTION public.can_manage_staff_meetings()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role IN ('admin', 'office_assistant') AND status = 'active'
  );
$function$;

GRANT SELECT ON public.school_staff_meetings TO authenticated;

DROP POLICY IF EXISTS "staff_meetings_select" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_select"
ON public.school_staff_meetings FOR SELECT
TO authenticated USING (true);

DROP POLICY IF EXISTS "staff_meetings_insert" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_insert"
ON public.school_staff_meetings FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());

DROP POLICY IF EXISTS "staff_meetings_update" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_update"
ON public.school_staff_meetings FOR UPDATE
TO authenticated USING (public.can_manage_staff_meetings()) WITH CHECK (public.can_manage_staff_meetings());

DROP POLICY IF EXISTS "staff_meetings_delete" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_delete"
ON public.school_staff_meetings FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());

-- 2. Staff Meeting Attendance table
CREATE TABLE IF NOT EXISTS public.school_staff_meeting_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  meeting_id uuid NOT NULL REFERENCES public.school_staff_meetings(id) ON DELETE CASCADE,
  staff_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  staff_name text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'present' CHECK (status IN ('present', 'late', 'absent')),
  marked_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (meeting_id, staff_user_id)
);

ALTER TABLE public.school_staff_meeting_attendance ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.school_staff_meeting_attendance TO authenticated;

DROP POLICY IF EXISTS "meeting_attendance_select" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_select"
ON public.school_staff_meeting_attendance FOR SELECT
TO authenticated USING (true);

DROP POLICY IF EXISTS "meeting_attendance_insert" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_insert"
ON public.school_staff_meeting_attendance FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());

DROP POLICY IF EXISTS "meeting_attendance_update" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_update"
ON public.school_staff_meeting_attendance FOR UPDATE
TO authenticated USING (public.can_manage_staff_meetings()) WITH CHECK (public.can_manage_staff_meetings());

DROP POLICY IF EXISTS "meeting_attendance_delete" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_delete"
ON public.school_staff_meeting_attendance FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());

-- 3. Staff Tasks table
CREATE TABLE IF NOT EXISTS public.school_staff_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  meeting_id uuid REFERENCES public.school_staff_meetings(id) ON DELETE CASCADE,
  assigned_to uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assigned_to_name text NOT NULL DEFAULT '',
  description text NOT NULL,
  due_date date NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'completed')),
  completed_at timestamptz,
  assigned_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  assigned_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.school_staff_tasks ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.school_staff_tasks TO authenticated;

DROP POLICY IF EXISTS "staff_tasks_select" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_select"
ON public.school_staff_tasks FOR SELECT
TO authenticated USING (true);

DROP POLICY IF EXISTS "staff_tasks_insert" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_insert"
ON public.school_staff_tasks FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());

-- Teachers can update their own task status (mark completed); admins/office can update all
DROP POLICY IF EXISTS "staff_tasks_update" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_update"
ON public.school_staff_tasks FOR UPDATE
TO authenticated
USING (public.can_manage_staff_meetings() OR assigned_to = auth.uid())
WITH CHECK (public.can_manage_staff_meetings() OR assigned_to = auth.uid());

DROP POLICY IF EXISTS "staff_tasks_delete" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_delete"
ON public.school_staff_tasks FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());

-- Indexes
CREATE INDEX IF NOT EXISTS idx_staff_meetings_date ON public.school_staff_meetings(meeting_date);
CREATE INDEX IF NOT EXISTS idx_staff_meetings_status ON public.school_staff_meetings(status);
CREATE INDEX IF NOT EXISTS idx_meeting_attendance_meeting ON public.school_staff_meeting_attendance(meeting_id);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_assigned_to ON public.school_staff_tasks(assigned_to);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_meeting ON public.school_staff_tasks(meeting_id);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_status ON public.school_staff_tasks(status);

-- Revoke EXECUTE on the helper from PUBLIC/anon (it's used internally by policies)
REVOKE EXECUTE ON FUNCTION public.can_manage_staff_meetings() FROM PUBLIC, anon;
