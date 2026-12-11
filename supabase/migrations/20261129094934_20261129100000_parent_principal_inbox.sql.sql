/*
# Parent-to-Principal Direct Inbox

1. New Tables
- `parent_principal_messages` — messages sent from the Student/Parent portal to the Admin.
  - id (uuid, PK)
  - student_id (uuid, FK to school_students, nullable — nullable so a parent with no linked child can still send)
  - sender_name (text) — the parent/guardian name
  - sender_user_id (uuid, FK to auth.users, nullable)
  - category (text) — 'suggestion' | 'complaint' | 'leave_request'
  - message_body (text)
  - status (text) — 'new' | 'read' | 'replied' (default 'new')
  - admin_reply (text, nullable)
  - replied_at (timestamptz, nullable)
  - replied_by (uuid, nullable)
  - created_at (timestamptz, default now())

2. Security
- RLS enabled.
- SELECT: any authenticated user can read messages they sent (by sender_user_id = auth.uid()); admins can read all.
- INSERT: any authenticated user can insert (parent/student sends the message). sender_user_id defaults to auth.uid().
- UPDATE: admin only (mark read/replied).
- DELETE: admin only.
- Grants: SELECT, INSERT, UPDATE, DELETE to authenticated.
*/

CREATE TABLE IF NOT EXISTS public.parent_principal_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid REFERENCES public.school_students(id) ON DELETE SET NULL,
  sender_name text NOT NULL DEFAULT '',
  sender_user_id uuid DEFAULT auth.uid(),
  category text NOT NULL DEFAULT 'suggestion'
    CHECK (category IN ('suggestion', 'complaint', 'leave_request')),
  message_body text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'new'
    CHECK (status IN ('new', 'read', 'replied')),
  admin_reply text,
  replied_at timestamptz,
  replied_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS parent_principal_messages_created_idx
  ON public.parent_principal_messages (created_at DESC);

ALTER TABLE public.parent_principal_messages ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.parent_principal_messages TO authenticated;

DROP POLICY IF EXISTS "parent_msgs_select" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_select"
ON public.parent_principal_messages FOR SELECT
TO authenticated
USING (
  public.is_current_user_admin()
  OR sender_user_id = auth.uid()
);

DROP POLICY IF EXISTS "parent_msgs_insert" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_insert"
ON public.parent_principal_messages FOR INSERT
TO authenticated
WITH CHECK (true);

DROP POLICY IF EXISTS "parent_msgs_update" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_update"
ON public.parent_principal_messages FOR UPDATE
TO authenticated
USING (public.is_current_user_admin())
WITH CHECK (public.is_current_user_admin());

DROP POLICY IF EXISTS "parent_msgs_delete" ON public.parent_principal_messages;
CREATE POLICY "parent_msgs_delete"
ON public.parent_principal_messages FOR DELETE
TO authenticated
USING (public.is_current_user_admin());
