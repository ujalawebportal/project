/*
# Add image_url to admin broadcast messages

## Purpose
The admin broadcast composer now supports an optional attached image (e.g. an
Eid Mubarak greeting card). That image needs to be stored alongside the existing
title/body/priority fields so the portal banner can display it inside the 3D
animated notice card.

## Changes
1. New column on `admin_broadcast_messages`:
   - `image_url` (text, nullable) — signed URL or data URL of the attached image.
     NULL means no image; the card renders without one.

## Security
- RLS is already enabled on this table; no policy changes are needed. The
  existing admin-only INSERT/UPDATE/DELETE policies and the target-role SELECT
  policy continue to govern access. The new column is covered by the existing
  `authenticated` grant (all columns).
- No new grants required — the existing `GRANT SELECT, INSERT, UPDATE, DELETE
  ON admin_broadcast_messages TO authenticated` already covers all columns.

## Notes
1. The column is nullable so existing rows are unaffected.
2. Re-running this migration is safe — `IF NOT EXISTS` guards the ALTER.
*/

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'admin_broadcast_messages' AND column_name = 'image_url'
  ) THEN
    ALTER TABLE admin_broadcast_messages ADD COLUMN image_url text;
  END IF;
END $$;
