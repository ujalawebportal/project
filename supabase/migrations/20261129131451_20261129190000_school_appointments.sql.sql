/*
# Create school_appointments table

## Purpose
Parents request meetings with the Principal or Class Teacher through the
Student/Parent portal. These requests route privately to the admin-only
Parent Inbox where the school can approve or decline them. The parent sees
a status badge (Pending / Approved / Declined) on their portal.

## New Tables
- `school_appointments`
  - `id` (uuid, PK)
  - `student_id` (uuid, nullable — links to school_students)
  - `requester_name` (text — parent's display name)
  - `requester_user_id` (uuid, nullable — auth user, defaults to auth.uid())
  - `meet_with` (text — 'principal' or 'class_teacher')
  - `preferred_date` (date — requested meeting date)
  - `preferred_time` (text — requested time slot, e.g. "10:00 AM")
  - `reason` (text — why the parent wants the meeting)
  - `status` (text — 'pending' | 'approved' | 'declined', default 'pending')
  - `admin_note` (text, nullable — note from admin when approving/declining)
  - `decided_at` (timestamptz, nullable)
  - `decided_by` (uuid, nullable)
  - `created_at` (timestamptz, default now())

## Security
- RLS enabled on `school_appointments`.
- `TO authenticated` — this is a sign-in app; only logged-in users interact.
- SELECT: authenticated users see their own appointments (by requester_user_id)
  OR admins see all appointments (is_current_user_admin()).
- INSERT: any authenticated user can create an appointment for themselves.
- UPDATE: only admin can approve/decline (is_current_user_admin()).
- DELETE: only admin can delete.
- Grants: SELECT, INSERT, UPDATE, DELETE to authenticated.
*/

CREATE TABLE IF NOT EXISTS school_appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid,
  requester_name text NOT NULL DEFAULT '',
  requester_user_id uuid DEFAULT auth.uid(),
  meet_with text NOT NULL DEFAULT 'principal',
  preferred_date date NOT NULL,
  preferred_time text NOT NULL DEFAULT '',
  reason text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending',
  admin_note text,
  decided_at timestamptz,
  decided_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school_appointments ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON school_appointments TO authenticated;

DROP POLICY IF EXISTS "appt_select_own_or_admin" ON school_appointments;
CREATE POLICY "appt_select_own_or_admin"
ON school_appointments FOR SELECT
TO authenticated
USING (
  requester_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
);

DROP POLICY IF EXISTS "appt_insert_self" ON school_appointments;
CREATE POLICY "appt_insert_self"
ON school_appointments FOR INSERT
TO authenticated
WITH CHECK (requester_user_id = auth.uid());

DROP POLICY IF EXISTS "appt_update_admin" ON school_appointments;
CREATE POLICY "appt_update_admin"
ON school_appointments FOR UPDATE
TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'))
WITH CHECK (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'));

DROP POLICY IF EXISTS "appt_delete_admin" ON school_appointments;
CREATE POLICY "appt_delete_admin"
ON school_appointments FOR DELETE
TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'));

CREATE INDEX IF NOT EXISTS idx_school_appointments_status ON school_appointments(status);
CREATE INDEX IF NOT EXISTS idx_school_appointments_requester ON school_appointments(requester_user_id);
