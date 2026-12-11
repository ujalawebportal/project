/*
# Create school_sticky_notes table

1. New Tables
- `school_sticky_notes`
  - `id` (uuid, primary key, default gen_random_uuid())
  - `user_id` (uuid, not null, default auth.uid() — the staff member who owns the note)
  - `content` (text, not null — the note body)
  - `color` (text, not null, default 'yellow' — one of: yellow, blue, pink, green)
  - `alarm_at` (timestamptz, nullable — optional date/time the alarm fires)
  - `is_done` (boolean, not null, default false — marks the note as completed)
  - `snoozed_until` (timestamptz, nullable — when snoozed, the alarm moves to this time)
  - `created_at` (timestamptz, default now())
  - `updated_at` (timestamptz, default now())

2. Purpose
- Each staff member (admin, accountant, office_assistant, teacher) gets a private sticky-notes
  board on their dashboard. Notes are color-coded and can carry an optional alarm date/time.
  When the alarm time arrives, the app plays a chime and shows a reminder modal.

3. Security
- Enable RLS on `school_sticky_notes`.
- Grant SELECT, INSERT, UPDATE, DELETE to `authenticated` only (app requires sign-in).
- Owner-scoped CRUD: each authenticated user can only read/write their own notes.
  - SELECT: auth.uid() = user_id
  - INSERT: auth.uid() = user_id (user_id defaults to auth.uid() so this holds even when omitted)
  - UPDATE: auth.uid() = user_id (USING + WITH CHECK)
  - DELETE: auth.uid() = user_id

4. Notes
- user_id defaults to auth.uid() so the frontend can insert without explicitly passing it.
- An index on user_id speeds up per-user fetching.
*/

CREATE TABLE IF NOT EXISTS school_sticky_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  content text NOT NULL,
  color text NOT NULL DEFAULT 'yellow' CHECK (color IN ('yellow', 'blue', 'pink', 'green')),
  alarm_at timestamptz,
  is_done boolean NOT NULL DEFAULT false,
  snoozed_until timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE school_sticky_notes ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS idx_sticky_notes_user_id ON school_sticky_notes (user_id);

GRANT SELECT, INSERT, UPDATE, DELETE ON school_sticky_notes TO authenticated;

DROP POLICY IF EXISTS "select_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "select_own_sticky_notes"
ON school_sticky_notes FOR SELECT
TO authenticated
USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "insert_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "insert_own_sticky_notes"
ON school_sticky_notes FOR INSERT
TO authenticated
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "update_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "update_own_sticky_notes"
ON school_sticky_notes FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "delete_own_sticky_notes" ON school_sticky_notes;
CREATE POLICY "delete_own_sticky_notes"
ON school_sticky_notes FOR DELETE
TO authenticated
USING (auth.uid() = user_id);
