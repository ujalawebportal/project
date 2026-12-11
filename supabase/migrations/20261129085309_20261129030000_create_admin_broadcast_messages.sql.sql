/*
# Create admin broadcast messages table

1. Purpose
   The principal/administrator can post a message that appears as a banner at
   the top of the target role's dashboard. This table stores those messages.

2. New Tables
   - `admin_broadcast_messages`
     - `id` (uuid, primary key)
     - `title` (text, not null)
     - `body` (text, not null)
     - `priority` (text, not null, default 'normal' — values: 'normal' | 'urgent')
     - `target_roles` (text[], not null — array of role names: 'admin', 'teacher', 'office_assistant', 'accountant', 'support_staff', 'parent', 'student', 'student_parent')
     - `posted_by` (uuid, not null — references auth.users)
     - `posted_by_name` (text, not null — the admin's full_name at time of posting)
     - `created_at` (timestamptz, default now())
     - `deleted_at` (timestamptz, nullable — soft delete; non-null means removed)
     - `expires_at` (timestamptz, nullable — optional expiry)

3. Security
   - Enable RLS on `admin_broadcast_messages`.
   - Grant SELECT to `authenticated` (all authenticated users can read messages
     targeted to their role — the policy filters rows).
   - Grant INSERT, UPDATE, DELETE to `authenticated` (admin-only via policy).
   - SELECT policy: a user sees a message if their role is in target_roles AND
     deleted_at is null AND (expires_at is null OR expires_at > now()).
   - INSERT/UPDATE/DELETE policies: only admin role can perform these.
     Admins are identified by matching auth.uid() to user_profiles where role = 'admin'.
   - No `anon` access — the app requires sign-in.
*/

CREATE TABLE IF NOT EXISTS admin_broadcast_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  body text NOT NULL,
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('normal', 'urgent')),
  target_roles text[] NOT NULL DEFAULT '{}',
  posted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  posted_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz,
  expires_at timestamptz
);

ALTER TABLE admin_broadcast_messages ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON admin_broadcast_messages TO authenticated;
GRANT INSERT, UPDATE, DELETE ON admin_broadcast_messages TO authenticated;

-- Helper: returns true if the current user is an admin
-- We use a SECURITY DEFINER function to check user_profiles so the policy
-- doesn't require SELECT on user_profiles.

CREATE OR REPLACE FUNCTION is_current_user_admin()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM user_profiles
    WHERE id = auth.uid() AND role = 'admin' AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION is_current_user_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION is_current_user_admin() TO authenticated;

-- SELECT: any authenticated user sees active messages targeting their role
DROP POLICY IF EXISTS "broadcast_select_for_target" ON admin_broadcast_messages;
CREATE POLICY "broadcast_select_for_target"
ON admin_broadcast_messages FOR SELECT
TO authenticated
USING (
  deleted_at IS NULL
  AND (expires_at IS NULL OR expires_at > now())
  AND (
    is_current_user_admin()
    OR EXISTS (
      SELECT 1 FROM user_profiles up
      WHERE up.id = auth.uid()
        AND up.role = ANY (admin_broadcast_messages.target_roles)
    )
  )
);

-- INSERT: only admin
DROP POLICY IF EXISTS "broadcast_insert_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_insert_admin"
ON admin_broadcast_messages FOR INSERT
TO authenticated
WITH CHECK (is_current_user_admin());

-- UPDATE: only admin (used for soft-delete via deleted_at)
DROP POLICY IF EXISTS "broadcast_update_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_update_admin"
ON admin_broadcast_messages FOR UPDATE
TO authenticated
USING (is_current_user_admin())
WITH CHECK (is_current_user_admin());

-- DELETE: only admin
DROP POLICY IF EXISTS "broadcast_delete_admin" ON admin_broadcast_messages;
CREATE POLICY "broadcast_delete_admin"
ON admin_broadcast_messages FOR DELETE
TO authenticated
USING (is_current_user_admin());

-- Index for efficient querying: active messages ordered by recency
CREATE INDEX IF NOT EXISTS idx_broadcast_active_created
ON admin_broadcast_messages (created_at DESC)
WHERE deleted_at IS NULL;
