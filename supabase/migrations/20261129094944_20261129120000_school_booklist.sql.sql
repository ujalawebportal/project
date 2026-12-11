/*
# School Booklist / Syllabus Directory

1. New Tables
- `school_booklist` — class-wise book entries (class, subject, title, publisher, edition).
  - id (uuid, PK)
  - class_name (text)
  - subject_name (text)
  - book_title (text)
  - publisher (text, nullable)
  - edition (text, nullable)
  - created_by (uuid, nullable)
  - created_at (timestamptz, default now())
  - updated_at (timestamptz, default now())

2. Security
- RLS enabled.
- SELECT: all authenticated users (every role can see the booklist).
- INSERT/UPDATE/DELETE: admin, office_assistant, accountant only (enforced via role check on user_profiles).
- Grants: SELECT to authenticated; INSERT, UPDATE, DELETE to authenticated (RLS restricts which roles can actually write).
*/

CREATE TABLE IF NOT EXISTS public.school_booklist (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  subject_name text NOT NULL,
  book_title text NOT NULL,
  publisher text,
  edition text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS school_booklist_class_idx
  ON public.school_booklist (class_name);

ALTER TABLE public.school_booklist ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.school_booklist TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.school_booklist TO authenticated;

-- Helper: is the current user allowed to manage the booklist (admin, office_assistant, accountant)?
CREATE OR REPLACE FUNCTION public.can_manage_booklist()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant', 'accountant')
      AND status = 'active'
  );
$$;

REVOKE EXECUTE ON FUNCTION public.can_manage_booklist() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_booklist() TO authenticated;

DROP POLICY IF EXISTS "booklist_select" ON public.school_booklist;
CREATE POLICY "booklist_select"
ON public.school_booklist FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "booklist_insert" ON public.school_booklist;
CREATE POLICY "booklist_insert"
ON public.school_booklist FOR INSERT
TO authenticated
WITH CHECK (public.can_manage_booklist());

DROP POLICY IF EXISTS "booklist_update" ON public.school_booklist;
CREATE POLICY "booklist_update"
ON public.school_booklist FOR UPDATE
TO authenticated
USING (public.can_manage_booklist())
WITH CHECK (public.can_manage_booklist());

DROP POLICY IF EXISTS "booklist_delete" ON public.school_booklist;
CREATE POLICY "booklist_delete"
ON public.school_booklist FOR DELETE
TO authenticated
USING (public.can_manage_booklist());
