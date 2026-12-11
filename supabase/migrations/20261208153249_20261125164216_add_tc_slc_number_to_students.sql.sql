DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_students'
      AND column_name = 'tc_slc_number'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN tc_slc_number text;
  END IF;
END $$;