/*
# Student Behavior & Complaints

1. New Tables
- `school_student_behavior` — records behavior entries and complaints for students.
  - id (uuid, PK)
  - student_id (uuid, FK to school_students ON DELETE CASCADE)
  - student_name (text, denormalized for display)
  - class_name (text, denormalized for filtering)
  - section_name (text, denormalized for filtering)
  - entry_date (date, the date the event occurred)
  - entry_type (text, CHECK IN 'positive', 'minor_warning', 'serious_complaint')
  - category (text, CHECK IN 'discipline', 'uniform', 'homework', 'behavior')
  - description (text, the details of the entry)
  - show_on_portal (boolean, default true — whether parents can see it)
  - recorded_by (uuid, FK to auth.users — the staff member who created it)
  - recorded_by_name (text, denormalized staff name)
  - created_at (timestamptz, default now())
  - updated_at (timestamptz, default now())

2. Security
- RLS enabled.
- SELECT: all authenticated users can read. Portal visibility is enforced via the
  portal_my_behavior RPC which checks parent_student_links ownership.
  Staff (admin, office_assistant, teacher) see all rows; teachers are further
  scoped client-side by their assigned sections.
- INSERT/UPDATE/DELETE: admin, office_assistant, and teacher only (enforced via
  role check on user_profiles). Accountant is excluded.
- grants: SELECT, INSERT, UPDATE, DELETE to authenticated (RLS restricts writes).
- SECURITY DEFINER helper `can_manage_behavior()` checks the caller's role.
- SECURITY DEFINER helper `portal_my_behavior(p_student_id)` returns parent-visible
  behavior entries for a given student, callable by the student's linked parent only.
*/

CREATE TABLE IF NOT EXISTS public.school_student_behavior (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  class_name text NOT NULL,
  section_name text NOT NULL DEFAULT '',
  entry_date date NOT NULL DEFAULT CURRENT_DATE,
  entry_type text NOT NULL DEFAULT 'minor_warning' CHECK (entry_type IN ('positive', 'minor_warning', 'serious_complaint')),
  category text NOT NULL DEFAULT 'behavior' CHECK (category IN ('discipline', 'uniform', 'homework', 'behavior')),
  description text NOT NULL DEFAULT '',
  show_on_portal boolean NOT NULL DEFAULT true,
  recorded_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  recorded_by_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS school_student_behavior_student_idx
  ON public.school_student_behavior (student_id);
CREATE INDEX IF NOT EXISTS school_student_behavior_class_idx
  ON public.school_student_behavior (class_name);
CREATE INDEX IF NOT EXISTS school_student_behavior_date_idx
  ON public.school_student_behavior (entry_date);
CREATE INDEX IF NOT EXISTS school_student_behavior_type_idx
  ON public.school_student_behavior (entry_type);

ALTER TABLE public.school_student_behavior ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_student_behavior TO authenticated;

-- Helper: can the current user manage behavior entries (admin, office_assistant, teacher)?
CREATE OR REPLACE FUNCTION public.can_manage_behavior()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant', 'teacher')
      AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.can_manage_behavior() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_behavior() TO authenticated;

-- Helper: portal users see behavior only for their own linked children, and only portal-visible entries
CREATE OR REPLACE FUNCTION public.portal_my_behavior(p_student_id uuid)
RETURNS TABLE (
  id uuid,
  student_name text,
  class_name text,
  section_name text,
  entry_date date,
  entry_type text,
  category text,
  description text,
  recorded_by_name text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT b.id, b.student_name, b.class_name, b.section_name, b.entry_date,
         b.entry_type, b.category, b.description, b.recorded_by_name
  FROM public.school_student_behavior b
  WHERE b.show_on_portal = true
    AND b.student_id = p_student_id
    AND EXISTS (
      SELECT 1 FROM public.parent_student_links spl
      WHERE spl.student_id = p_student_id
        AND spl.parent_user_id = auth.uid()
    );
$$;

REVOKE EXECUTE ON FUNCTION public.portal_my_behavior(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_my_behavior(uuid) TO authenticated;

DROP POLICY IF EXISTS "behavior_select" ON public.school_student_behavior;
CREATE POLICY "behavior_select"
ON public.school_student_behavior FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "behavior_insert" ON public.school_student_behavior;
CREATE POLICY "behavior_insert"
ON public.school_student_behavior FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_behavior());

DROP POLICY IF EXISTS "behavior_update" ON public.school_student_behavior;
CREATE POLICY "behavior_update"
ON public.school_student_behavior FOR UPDATE
TO authenticated
USING (public.can_manage_behavior())
WITH CHECK (public.can_manage_behavior());

DROP POLICY IF EXISTS "behavior_delete" ON public.school_student_behavior;
CREATE POLICY "behavior_delete"
ON public.school_student_behavior FOR DELETE
TO authenticated
USING (public.can_manage_behavior());
