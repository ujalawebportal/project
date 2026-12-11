/*
# Wall of Fame showcase

1. Purpose
A two-card showcase of the school's star students — one from the Junior Section and
one from the Senior Section — shown on every dashboard. Each card holds a photo, the
student's name, class, a short description and the section badge.

2. New tables
- `school_wall_of_fame`
  - `slot` (text, primary key): which card the entry fills, `junior` or `senior`.
  - `full_name` (text): the student's name.
  - `class_name` (text): the student's class and section.
  - `description` (text): a short achievement note shown under the photo.
  - `photo_url` (text): the student's photo, stored as an encoded image.
  - `updated_at` (timestamp): when the entry was last changed.

3. Security
- RLS is enabled. Every signed-in user (all five roles and the family portal) can read
  the showcase — it is intentionally shared school-wide content, hence USING (true) on
  the read policy.
- Nobody writes to the table directly from the browser. Saving goes through the
  `wall_of_fame_upsert` SECURITY DEFINER function, which only allows administrators,
  office assistants and accountants. Teachers and family portal accounts cannot change
  it.
- EXECUTE on the function is revoked from PUBLIC and anon, granted to authenticated.
*/

CREATE TABLE IF NOT EXISTS public.school_wall_of_fame (
  slot text PRIMARY KEY CHECK (slot IN ('junior', 'senior')),
  full_name text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  description text NOT NULL DEFAULT '',
  photo_url text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.school_wall_of_fame ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Signed-in users can view wall of fame" ON public.school_wall_of_fame;
CREATE POLICY "Signed-in users can view wall of fame"
ON public.school_wall_of_fame FOR SELECT
TO authenticated
USING (true);

GRANT SELECT ON public.school_wall_of_fame TO authenticated;

CREATE OR REPLACE FUNCTION public.wall_of_fame_upsert(
  p_slot text,
  p_full_name text,
  p_class_name text,
  p_description text,
  p_photo_url text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND status = 'active'
      AND role IN ('admin', 'office_assistant', 'accountant')
  ) THEN
    RAISE EXCEPTION 'Only the administrator, office assistant or accountant can edit the Wall of Fame';
  END IF;

  IF p_slot NOT IN ('junior', 'senior') THEN
    RAISE EXCEPTION 'That Wall of Fame card does not exist';
  END IF;

  INSERT INTO public.school_wall_of_fame (slot, full_name, class_name, description, photo_url, updated_at)
  VALUES (p_slot, btrim(p_full_name), btrim(p_class_name), btrim(p_description), p_photo_url, now())
  ON CONFLICT (slot) DO UPDATE SET
    full_name = EXCLUDED.full_name,
    class_name = EXCLUDED.class_name,
    description = EXCLUDED.description,
    photo_url = EXCLUDED.photo_url,
    updated_at = now();
END $$;

REVOKE EXECUTE ON FUNCTION public.wall_of_fame_upsert(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.wall_of_fame_upsert(text, text, text, text, text) TO authenticated;
