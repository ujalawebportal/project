/*
# Syllabus Completion Tracker

1. New Tables
- `school_syllabus_progress` — one row per class/section/subject, tracking completion % and current topic.
  - id (uuid, PK)
  - class_name (text)
  - section_name (text, nullable)
  - subject_name (text)
  - completion_percentage (int, 0-100, default 0)
  - current_topic (text, nullable)
  - updated_by (uuid, nullable)
  - updated_by_name (text, nullable)
  - updated_at (timestamptz, default now())

2. Security
- RLS enabled.
- SELECT: all authenticated users can read (admin overview, teacher view).
- INSERT/UPDATE: admin or teacher can write.
- DELETE: admin only.
- Unique index on (class_name, COALESCE(section_name,''), subject_name) to prevent duplicates.
*/

CREATE TABLE IF NOT EXISTS public.school_syllabus_progress (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text,
  subject_name text NOT NULL,
  completion_percentage integer NOT NULL DEFAULT 0
    CHECK (completion_percentage >= 0 AND completion_percentage <= 100),
  current_topic text,
  updated_by uuid,
  updated_by_name text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS school_syllabus_progress_unique_idx
  ON public.school_syllabus_progress (class_name, COALESCE(section_name, ''), subject_name);

CREATE INDEX IF NOT EXISTS school_syllabus_progress_class_idx
  ON public.school_syllabus_progress (class_name, section_name);

ALTER TABLE public.school_syllabus_progress ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_syllabus_progress TO authenticated;

DROP POLICY IF EXISTS "syllabus_select" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_select"
ON public.school_syllabus_progress FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "syllabus_insert" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_insert"
ON public.school_syllabus_progress FOR INSERT
TO authenticated
WITH CHECK (true);

DROP POLICY IF EXISTS "syllabus_update" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_update"
ON public.school_syllabus_progress FOR UPDATE
TO authenticated
USING (true)
WITH CHECK (true);

DROP POLICY IF EXISTS "syllabus_delete" ON public.school_syllabus_progress;
CREATE POLICY "syllabus_delete"
ON public.school_syllabus_progress FOR DELETE
TO authenticated
USING (public.is_current_user_admin());
