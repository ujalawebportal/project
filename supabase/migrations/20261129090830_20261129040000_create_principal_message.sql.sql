/*
# Create principal_message table

1. Purpose
   Stores a single permanent message from the principal that appears as a
   classic "Principal's Desk" card on portal and staff dashboards. The admin
   edits the greeting, message body, principal name, designation, and photo.

2. New Tables
   - `principal_message`
     - `id` (text, primary key — always 'default', singleton row)
     - `greeting` (text, not null, default 'Dear Students & Parents,')
     - `body` (text, not null, default motivational message)
     - `principal_name` (text, not null, default 'Principal')
     - `designation` (text, not null, default 'Principal')
     - `photo_url` (text, nullable — data URL of the principal's photo)
     - `updated_at` (timestamptz, default now())
     - `updated_by` (uuid, nullable — references auth.users)

3. Security
   - Enable RLS on `principal_message`.
   - Grant SELECT to `authenticated` (all signed-in users can read).
   - Grant INSERT, UPDATE to `authenticated` (admin-only via policy).
   - SELECT policy: any authenticated user can read the singleton row.
   - INSERT/UPDATE policy: only admin role can write.
   - Uses the existing `is_current_user_admin()` helper function.
   - No DELETE — the row is permanent and singleton.
*/

CREATE TABLE IF NOT EXISTS principal_message (
  id text PRIMARY KEY DEFAULT 'default',
  greeting text NOT NULL DEFAULT 'Dear Students & Parents,',
  body text NOT NULL DEFAULT 'Welcome to our school. Education is the most powerful weapon which you can use to change the world. Let us work together to make this academic year a memorable and successful one for every student.',
  principal_name text NOT NULL DEFAULT 'Principal',
  designation text NOT NULL DEFAULT 'Principal',
  photo_url text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);

ALTER TABLE principal_message ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON principal_message TO authenticated;
GRANT INSERT, UPDATE ON principal_message TO authenticated;

-- SELECT: any authenticated user can read the principal's message
DROP POLICY IF EXISTS "principal_message_select" ON principal_message;
CREATE POLICY "principal_message_select"
ON principal_message FOR SELECT
TO authenticated
USING (true);

-- INSERT: only admin
DROP POLICY IF EXISTS "principal_message_insert_admin" ON principal_message;
CREATE POLICY "principal_message_insert_admin"
ON principal_message FOR INSERT
TO authenticated
WITH CHECK (is_current_user_admin());

-- UPDATE: only admin
DROP POLICY IF EXISTS "principal_message_update_admin" ON principal_message;
CREATE POLICY "principal_message_update_admin"
ON principal_message FOR UPDATE
TO authenticated
USING (is_current_user_admin())
WITH CHECK (is_current_user_admin());

-- Seed the default row so the card always has content to show
INSERT INTO principal_message (id)
VALUES ('default')
ON CONFLICT (id) DO NOTHING;
