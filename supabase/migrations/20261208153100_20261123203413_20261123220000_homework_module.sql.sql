-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.school_homework (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL,
  subject_name text NOT NULL,
  title text NOT NULL,
  details text,
  homework_date date NOT NULL DEFAULT CURRENT_DATE,
  due_date date,
  attachment_url text,
  status text NOT NULL DEFAULT 'draft',
  assigned_by uuid,
  assigned_by_name text,
  published_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_status_check CHECK (status IN ('draft', 'published')),
  CONSTRAINT school_homework_title_check CHECK (length(btrim(title)) BETWEEN 2 AND 120),
  CONSTRAINT school_homework_subject_check CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_homework_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_homework_due_check CHECK (due_date IS NULL OR due_date >= homework_date)
);

CREATE UNIQUE INDEX IF NOT EXISTS school_homework_key
  ON public.school_homework (
    lower(btrim(class_name)),
    lower(btrim(section_name)),
    lower(btrim(subject_name)),
    homework_date
  );

CREATE INDEX IF NOT EXISTS school_homework_class_date_idx
  ON public.school_homework (class_name, section_name, homework_date DESC);

CREATE INDEX IF NOT EXISTS school_homework_date_idx
  ON public.school_homework (homework_date DESC);

CREATE TABLE IF NOT EXISTS public.school_homework_completions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id uuid NOT NULL REFERENCES public.school_homework(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending',
  remarks text,
  marked_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_completions_status_check
    CHECK (status IN ('pending', 'submitted', 'late', 'missing'))
);

CREATE UNIQUE INDEX IF NOT EXISTS school_homework_completions_key
  ON public.school_homework_completions (homework_id, student_id);

CREATE INDEX IF NOT EXISTS school_homework_completions_student_idx
  ON public.school_homework_completions (student_id);

-- ---------------------------------------------------------------------------
-- Server-side checks
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.school_homework_validate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.status = 'published' AND NEW.published_at IS NULL THEN
    NEW.published_at := now();
  END IF;

  IF NEW.status = 'draft' THEN
    NEW.published_at := NULL;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.school_homework_validate() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS school_homework_validate_trg ON public.school_homework;
CREATE TRIGGER school_homework_validate_trg
  BEFORE INSERT OR UPDATE ON public.school_homework
  FOR EACH ROW EXECUTE FUNCTION public.school_homework_validate();

-- ---------------------------------------------------------------------------
-- Read-only view of published homework for a parent or a student
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.portal_homework()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_staff boolean;
  v_students jsonb;
  v_entries jsonb;
BEGIN
  v_staff := public.is_staff();

  -- The records this account is allowed to see: a student's own record, or a
  -- parent's linked children. Staff have the full module and get nothing here.
  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
  INTO v_students
  FROM (
    SELECT s.id,
           s.full_name,
           s.class_name,
           s.section_name,
           GREATEST(0, COALESCE(s.fee_balance, 0)) AS due_amount
    FROM public.school_students s
    WHERE s.status = 'active'
      AND (
        s.id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid()
            AND psl.student_id = s.id
        )
      )
  ) t;

  -- A pending balance holds homework back for a parent or a student, exactly as
  -- it does for exam results. Staff are never held back.
  IF NOT v_staff AND EXISTS (
    SELECT 1
    FROM jsonb_array_elements(v_students) AS e
    WHERE (e->>'due_amount')::numeric > 0
  ) THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'students', v_students,
      'due_amount', (
        SELECT COALESCE(SUM((e->>'due_amount')::numeric), 0)
        FROM jsonb_array_elements(v_students) AS e
      ),
      'entries', '[]'::jsonb
    );
  END IF;

  -- Only published homework is ever returned, and only for the classes the
  -- linked records are actually in.
  SELECT COALESCE(jsonb_agg(row_to_json(h) ORDER BY h.homework_date DESC, h.subject_name), '[]'::jsonb)
  INTO v_entries
  FROM (
    SELECT hw.id,
           hw.class_name,
           hw.section_name,
           hw.subject_name,
           hw.title,
           hw.details,
           hw.homework_date,
           hw.due_date,
           hw.attachment_url,
           hw.assigned_by_name,
           hw.published_at,
           hw.created_at,
           COALESCE(
             (SELECT jsonb_agg(jsonb_build_object(
                       'student_id', c.student_id,
                       'status', c.status,
                       'remarks', c.remarks))
              FROM public.school_homework_completions c
              WHERE c.homework_id = hw.id
                AND c.student_id IN (
                  SELECT (e->>'id')::uuid FROM jsonb_array_elements(v_students) AS e
                )),
             '[]'::jsonb
           ) AS completions
    FROM public.school_homework hw
    WHERE hw.status = 'published'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements(v_students) AS e
        WHERE e->>'class_name' = hw.class_name
          AND e->>'section_name' = hw.section_name
      )
      AND hw.homework_date >= (CURRENT_DATE - INTERVAL '60 days')
    ORDER BY hw.homework_date DESC, hw.subject_name
    LIMIT 200
  ) h;

  RETURN jsonb_build_object(
    'blocked', false,
    'students', v_students,
    'entries', v_entries
  );
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.portal_homework() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.portal_homework() TO authenticated;

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------

ALTER TABLE public.school_homework ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_homework_completions ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.school_homework FROM anon, authenticated;
REVOKE ALL ON public.school_homework_completions FROM anon, authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework_completions TO authenticated;

-- Homework -----------------------------------------------------------------
DROP POLICY IF EXISTS "Staff can read homework" ON public.school_homework;
CREATE POLICY "Staff can read homework"
ON public.school_homework FOR SELECT
TO authenticated
USING (is_staff());

DROP POLICY IF EXISTS "Teachers can add homework" ON public.school_homework;
CREATE POLICY "Teachers can add homework"
ON public.school_homework FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());

DROP POLICY IF EXISTS "Teachers can edit homework" ON public.school_homework;
CREATE POLICY "Teachers can edit homework"
ON public.school_homework FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());

DROP POLICY IF EXISTS "Teachers can remove homework" ON public.school_homework;
CREATE POLICY "Teachers can remove homework"
ON public.school_homework FOR DELETE
TO authenticated
USING (is_exam_staff());

-- Completions --------------------------------------------------------------
DROP POLICY IF EXISTS "Staff can read homework completions" ON public.school_homework_completions;
CREATE POLICY "Staff can read homework completions"
ON public.school_homework_completions FOR SELECT
TO authenticated
USING (is_staff());

DROP POLICY IF EXISTS "Teachers can record homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can record homework completions"
ON public.school_homework_completions FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());

DROP POLICY IF EXISTS "Teachers can update homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can update homework completions"
ON public.school_homework_completions FOR UPDATE
TO authenticated
USING (is_exam_staff())
WITH CHECK (is_exam_staff());

DROP POLICY IF EXISTS "Teachers can remove homework completions" ON public.school_homework_completions;
CREATE POLICY "Teachers can remove homework completions"
ON public.school_homework_completions FOR DELETE
TO authenticated
USING (is_exam_staff());