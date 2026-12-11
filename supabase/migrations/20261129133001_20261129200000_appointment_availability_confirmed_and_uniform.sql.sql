/*
# Appointment availability, confirmed date/time, and school uniforms

## Purpose
1. Let admin and teachers set their "Available Days & Visiting Hours" so parents see them
   inside the Book Appointment modal.
2. Let admin/teacher confirm or adjust the exact date, time and venue when approving an
   appointment; display the confirmed schedule on the parent portal.
3. Store Summer and Winter school uniform photos and dress descriptions (boys & girls).

## Changes to existing table `school_appointments`
- ADD COLUMN `confirmed_date` date  — the final date admin/teacher sets when approving
- ADD COLUMN `confirmed_time` text  — the final time slot admin/teacher sets
- ADD COLUMN `venue` text           — where the meeting will take place
- ADD COLUMN `target_user_id` uuid  — the teacher being requested (for class_teacher meetings)
- UPDATE policy: allow teachers to update appointments where target_user_id = auth.uid()

## New Table `school_appointment_availability`
- `id` (uuid, PK)
- `owner_user_id` (uuid, NOT NULL, DEFAULT auth.uid()) — the admin or teacher who sets hours
- `owner_role` (text) — 'principal' or 'class_teacher'
- `available_days` (text[]) — e.g. {'Mon','Tue','Wed','Thu','Fri'}
- `start_time` (text) — e.g. '10:00 AM'
- `end_time` (text) — e.g. '12:30 PM'
- `note` (text, nullable) — optional note shown to parents
- `updated_at` (timestamptz)
- RLS: owner can SELECT/INSERT/UPDATE/DELETE their own row; all authenticated can SELECT
  (so parents can see availability).

## New Table `school_uniforms`
- `id` (uuid, PK)
- `season` (text) — 'summer' or 'winter'
- `gender` (text) — 'boys' or 'girls'
- `description` (text) — dress description
- `image_url` (text) — signed URL of uploaded photo
- `created_by` (uuid, nullable)
- `created_at` (timestamptz)
- `updated_at` (timestamptz)
- RLS: all authenticated can SELECT; only admin/office_assistant/accountant can INSERT/UPDATE/DELETE

## Security
- RLS enabled on both new tables.
- Grants: SELECT to authenticated on both; INSERT/UPDATE/DELETE to authenticated on both
  (RLS policies enforce the actual restrictions).
- school_appointments UPDATE policy expanded so teachers can update rows targeting them.
*/

-- ===== school_appointments new columns =====
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'confirmed_date') THEN
    ALTER TABLE school_appointments ADD COLUMN confirmed_date date;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'confirmed_time') THEN
    ALTER TABLE school_appointments ADD COLUMN confirmed_time text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'venue') THEN
    ALTER TABLE school_appointments ADD COLUMN venue text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'target_user_id') THEN
    ALTER TABLE school_appointments ADD COLUMN target_user_id uuid;
  END IF;
END $$;

-- Expand UPDATE policy so teachers can also confirm appointments targeted to them
DROP POLICY IF EXISTS "appt_update_admin" ON school_appointments;
CREATE POLICY "appt_update_admin_or_target"
ON school_appointments FOR UPDATE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
)
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
);

-- Let teachers see appointments targeted to them (SELECT)
DROP POLICY IF EXISTS "appt_select_own_or_admin" ON school_appointments;
CREATE POLICY "appt_select_own_or_admin_or_target"
ON school_appointments FOR SELECT
TO authenticated
USING (
  requester_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_school_appointments_target ON school_appointments(target_user_id);

-- ===== school_appointment_availability =====
CREATE TABLE IF NOT EXISTS school_appointment_availability (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id uuid NOT NULL DEFAULT auth.uid(),
  owner_role text NOT NULL DEFAULT 'principal',
  available_days text[] NOT NULL DEFAULT '{}',
  start_time text NOT NULL DEFAULT '',
  end_time text NOT NULL DEFAULT '',
  note text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school_appointment_availability ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON school_appointment_availability TO authenticated;

-- Everyone authenticated can see availability (parents need to read it)
DROP POLICY IF EXISTS "avail_select_all" ON school_appointment_availability;
CREATE POLICY "avail_select_all"
ON school_appointment_availability FOR SELECT
TO authenticated
USING (true);

-- Only the owner can insert/update/delete their own availability
DROP POLICY IF EXISTS "avail_insert_own" ON school_appointment_availability;
CREATE POLICY "avail_insert_own"
ON school_appointment_availability FOR INSERT
TO authenticated
WITH CHECK (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "avail_update_own" ON school_appointment_availability;
CREATE POLICY "avail_update_own"
ON school_appointment_availability FOR UPDATE
TO authenticated
USING (owner_user_id = auth.uid())
WITH CHECK (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "avail_delete_own" ON school_appointment_availability;
CREATE POLICY "avail_delete_own"
ON school_appointment_availability FOR DELETE
TO authenticated
USING (owner_user_id = auth.uid());

-- ===== school_uniforms =====
CREATE TABLE IF NOT EXISTS school_uniforms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  season text NOT NULL,
  gender text NOT NULL,
  description text NOT NULL DEFAULT '',
  image_url text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school_uniforms ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON school_uniforms TO authenticated;

-- All authenticated can see uniforms
DROP POLICY IF EXISTS "uniform_select_all" ON school_uniforms;
CREATE POLICY "uniform_select_all"
ON school_uniforms FOR SELECT
TO authenticated
USING (true);

-- Only admin, office_assistant, accountant can insert/update/delete
DROP POLICY IF EXISTS "uniform_insert_admin" ON school_uniforms;
CREATE POLICY "uniform_insert_admin"
ON school_uniforms FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);

DROP POLICY IF EXISTS "uniform_update_admin" ON school_uniforms;
CREATE POLICY "uniform_update_admin"
ON school_uniforms FOR UPDATE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
)
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);

DROP POLICY IF EXISTS "uniform_delete_admin" ON school_uniforms;
CREATE POLICY "uniform_delete_admin"
ON school_uniforms FOR DELETE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);
