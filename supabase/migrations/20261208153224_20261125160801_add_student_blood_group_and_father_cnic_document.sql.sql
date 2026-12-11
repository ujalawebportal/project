DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'blood_group'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN blood_group text;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic text;
  END IF;
END $$;