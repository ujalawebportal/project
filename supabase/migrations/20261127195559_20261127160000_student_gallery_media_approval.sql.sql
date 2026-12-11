/*
# Student Photo & Video Sharing (Parent Gallery) with Administrator Approval Lock

## 1. Purpose
Adds the "Parent Gallery" module: a teacher or the accountant can share a photo or
video of a student (or a whole class) with that child's family, but nothing reaches
the Parent Portal until an administrator approves it. Every upload starts as
`pending`; the administrator either approves it (which publishes it and notifies the
parents) or rejects and removes it.

## 2. New table: school_gallery_media
One row per shared photo or video.
- `id` uuid primary key.
- `target_type` text, required, 'student' or 'class' — whether this item is for one
  child or for a whole class.
- `student_id` uuid, references `school_students` (cascade delete) — the child the
  item is for when `target_type = 'student'`; NULL for a class item.
- `student_name` text, optional — the child's name at the time of sharing.
- `class_name` / `section_name` text, required — the class and section the item
  belongs to (also used to reach every family of a class item).
- `title` text, required — a short caption shown as the heading.
- `caption` text, optional — the longer note from the uploader.
- `media_type` text, required, 'image' or 'video'.
- `media_url` text, required — the picture or video itself, stored as a data URL so
  the media is protected by row level security (it is never reachable by a link).
- `uploader_id` uuid, references `user_profiles` (set null if removed) and
  `uploader_name` text, required — who shared it.
- `uploader_role` text, required — 'admin', 'teacher', 'accountant' or
  'office_assistant'.
- `status` text, required, defaults to 'pending' — 'pending', 'approved' or
  'rejected'.
- `approved_by` / `approved_at` / `reviewed_at` — set only by the review function.
- `created_at` / `updated_at` timestamptz.

## 3. Rules enforced in the database
- A student item must carry a student; a class item must not (check constraint).
- Media type, status and uploader role are limited to their allowed values.
- Title, class, section and media length are bounded; media is capped at 12,000,000
  characters so a hand-made request cannot store an unbounded blob.
- A trigger refuses an item with no title or no media and keeps `updated_at` fresh.

## 4. Security
- RLS is enabled. `anon` is revoked; only signed-in accounts reach the table.
- Staff (`is_staff()`) may read every item and may insert new items, but only ever
  as `pending` with all approval fields empty.
- A parent or student may read ONLY items whose status is `approved` AND that belong
  to their own child (a student item) or their own child's class and section (a class
  item). A pending or rejected item is invisible outside the school staff.
- UPDATE is granted only on the review columns and restricted to administrators, so a
  teacher cannot approve their own upload by a direct write.
- DELETE is allowed for an administrator (Reject / Delete) and for the uploader while
  the item is still pending (withdraw).

## 5. Function: review_gallery_media(p_media_id, p_decision)
Administrator only. Approves or rejects one item. On a fresh approval it writes the
in-app notifications the Parent Portal shows: one notice per target child (the single
child for a student item, or every active child in the class for a class item).
Notifications use a NULL `attendance_date`, so several gallery notices can exist on
the same day without colliding with the per-day unique index.

## 6. Notes
- No existing table, column or row is touched or removed. Nothing is deleted.
- Safe to re-run: every statement is guarded or dropped before being created.
*/

-- ---------------------------------------------------------------------------
-- 1. The media table
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.school_gallery_media (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  target_type text NOT NULL DEFAULT 'student',
  student_id uuid REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text,
  class_name text NOT NULL,
  section_name text NOT NULL,
  title text NOT NULL,
  caption text,
  media_type text NOT NULL,
  media_url text NOT NULL,
  uploader_id uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  uploader_name text NOT NULL,
  uploader_role text NOT NULL,
  status text NOT NULL DEFAULT 'pending',
  approved_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  approved_at timestamptz,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_gallery_media_target_type_check CHECK (target_type IN ('student', 'class')),
  CONSTRAINT school_gallery_media_media_type_check CHECK (media_type IN ('image', 'video')),
  CONSTRAINT school_gallery_media_status_check CHECK (status IN ('pending', 'approved', 'rejected')),
  CONSTRAINT school_gallery_media_role_check CHECK (uploader_role IN ('admin', 'teacher', 'accountant', 'office_assistant')),
  CONSTRAINT school_gallery_media_target_check CHECK (
    (target_type = 'student' AND student_id IS NOT NULL)
    OR (target_type = 'class' AND student_id IS NULL)
  ),
  CONSTRAINT school_gallery_media_title_check CHECK (length(btrim(title)) BETWEEN 1 AND 120),
  CONSTRAINT school_gallery_media_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_gallery_media_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_gallery_media_media_url_check CHECK (length(media_url) BETWEEN 20 AND 12000000)
);

CREATE INDEX IF NOT EXISTS school_gallery_media_status_idx
  ON public.school_gallery_media (status, created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_student_idx
  ON public.school_gallery_media (student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_class_idx
  ON public.school_gallery_media (lower(btrim(class_name)), lower(btrim(section_name)), created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_uploader_idx
  ON public.school_gallery_media (uploader_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- 2. Keep updated_at fresh and refuse an empty item
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.touch_gallery_media()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF length(btrim(coalesce(NEW.title, ''))) = 0
     OR length(btrim(coalesce(NEW.media_url, ''))) = 0
     OR length(btrim(coalesce(NEW.class_name, ''))) = 0
     OR length(btrim(coalesce(NEW.section_name, ''))) = 0 THEN
    RAISE EXCEPTION 'A gallery item needs a title, a class and a photo or video.';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.touch_gallery_media() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS school_gallery_media_touch ON public.school_gallery_media;
CREATE TRIGGER school_gallery_media_touch
BEFORE INSERT OR UPDATE ON public.school_gallery_media
FOR EACH ROW EXECUTE FUNCTION public.touch_gallery_media();

-- ---------------------------------------------------------------------------
-- 3. Administrator review: approve (and notify parents) or reject
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.review_gallery_media(
  p_media_id uuid,
  p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_media public.school_gallery_media;
  v_decision text := lower(btrim(coalesce(p_decision, '')));
  v_title text;
  v_body text;
  v_notices integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject gallery media.';
  END IF;

  IF v_decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'A review decision must be approved or rejected.';
  END IF;

  SELECT * INTO v_media
  FROM public.school_gallery_media
  WHERE id = p_media_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'That gallery item no longer exists.';
  END IF;

  UPDATE public.school_gallery_media
     SET status = v_decision,
         approved_by = CASE WHEN v_decision = 'approved' THEN auth.uid() ELSE NULL END,
         approved_at = CASE WHEN v_decision = 'approved' THEN now() ELSE NULL END,
         reviewed_at = now(),
         updated_at = now()
   WHERE id = p_media_id;

  IF v_decision = 'approved' AND v_media.status <> 'approved' THEN
    v_title := CASE WHEN v_media.media_type = 'video' THEN 'New video from school' ELSE 'New photo from school' END;
    v_body := format(
      '%s shared "%s" for %s %s.%s',
      v_media.uploader_name,
      v_media.title,
      v_media.class_name,
      v_media.section_name,
      CASE WHEN v_media.caption IS NULL OR btrim(v_media.caption) = '' THEN '' ELSE ' ' || v_media.caption END
    );

    IF v_media.target_type = 'student' THEN
      INSERT INTO public.school_portal_notifications
        (student_id, notification_type, title, body, attendance_date, created_by)
      VALUES
        (v_media.student_id, 'gallery_media', v_title, v_body, NULL, auth.uid());
      GET DIAGNOSTICS v_notices = ROW_COUNT;
    ELSE
      INSERT INTO public.school_portal_notifications
        (student_id, notification_type, title, body, attendance_date, created_by)
      SELECT s.id, 'gallery_media', v_title, v_body, NULL, auth.uid()
      FROM public.school_students s
      WHERE s.status = 'active'
        AND lower(btrim(s.class_name)) = lower(btrim(v_media.class_name))
        AND lower(btrim(s.section_name)) = lower(btrim(v_media.section_name));
      GET DIAGNOSTICS v_notices = ROW_COUNT;
    END IF;
  END IF;

  RETURN jsonb_build_object('status', v_decision, 'parent_notices', v_notices);
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.review_gallery_media(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_gallery_media(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Row level security
-- ---------------------------------------------------------------------------

ALTER TABLE public.school_gallery_media ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.school_gallery_media FROM anon, authenticated;

GRANT SELECT, INSERT, DELETE ON public.school_gallery_media TO authenticated;
GRANT UPDATE (status, approved_by, approved_at, reviewed_at) ON public.school_gallery_media TO authenticated;

DROP POLICY IF EXISTS "Staff can read gallery media" ON public.school_gallery_media;
CREATE POLICY "Staff can read gallery media"
ON public.school_gallery_media FOR SELECT
TO authenticated
USING (public.is_staff());

DROP POLICY IF EXISTS "Families can read approved gallery media" ON public.school_gallery_media;
CREATE POLICY "Families can read approved gallery media"
ON public.school_gallery_media FOR SELECT
TO authenticated
USING (
  status = 'approved'
  AND (
    (
      target_type = 'student'
      AND (
        student_id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid()
            AND psl.student_id = school_gallery_media.student_id
        )
      )
    )
    OR (
      target_type = 'class'
      AND EXISTS (
        SELECT 1 FROM public.school_students s
        WHERE s.status = 'active'
          AND lower(btrim(s.class_name)) = lower(btrim(school_gallery_media.class_name))
          AND lower(btrim(s.section_name)) = lower(btrim(school_gallery_media.section_name))
          AND (
            s.id = public.own_student_id()
            OR EXISTS (
              SELECT 1 FROM public.parent_student_links psl
              WHERE psl.parent_user_id = auth.uid()
                AND psl.student_id = s.id
            )
          )
      )
    )
  )
);

DROP POLICY IF EXISTS "Staff can share gallery media" ON public.school_gallery_media;
CREATE POLICY "Staff can share gallery media"
ON public.school_gallery_media FOR INSERT
TO authenticated
WITH CHECK (
  public.is_staff()
  AND status = 'pending'
  AND approved_at IS NULL
  AND approved_by IS NULL
  AND reviewed_at IS NULL
);

DROP POLICY IF EXISTS "Admins can review gallery media" ON public.school_gallery_media;
CREATE POLICY "Admins can review gallery media"
ON public.school_gallery_media FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins and uploaders can remove gallery media" ON public.school_gallery_media;
CREATE POLICY "Admins and uploaders can remove gallery media"
ON public.school_gallery_media FOR DELETE
TO authenticated
USING (public.is_admin() OR (uploader_id = auth.uid() AND status = 'pending'));
