DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'submitted_father_cnic_file'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN submitted_father_cnic_file text;
  END IF;
END $$;