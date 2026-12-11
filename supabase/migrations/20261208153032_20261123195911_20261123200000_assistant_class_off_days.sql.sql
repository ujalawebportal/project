CREATE TABLE IF NOT EXISTS public.school_class_off_days (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  off_date date NOT NULL,
  class_name text NOT NULL,
  note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  CONSTRAINT school_class_off_days_unique UNIQUE (off_date, class_name)
);

CREATE INDEX IF NOT EXISTS school_class_off_days_date_idx ON public.school_class_off_days (off_date);

ALTER TABLE public.school_class_off_days ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_class_off_days TO authenticated;

DROP POLICY IF EXISTS "Class off days are readable by signed-in users" ON public.school_class_off_days;
CREATE POLICY "Class off days are readable by signed-in users"
ON public.school_class_off_days FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "Staff can add class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can add class off days"
ON public.school_class_off_days FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());

DROP POLICY IF EXISTS "Staff can change class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can change class off days"
ON public.school_class_off_days FOR UPDATE
TO authenticated
USING (public.is_staff())
WITH CHECK (public.is_staff());

DROP POLICY IF EXISTS "Staff can remove class off days" ON public.school_class_off_days;
CREATE POLICY "Staff can remove class off days"
ON public.school_class_off_days FOR DELETE
TO authenticated
USING (public.is_staff());