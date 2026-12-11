ALTER TABLE school_half_day_leaves
  DROP CONSTRAINT IF EXISTS school_half_day_leaves_student_id_fkey;

ALTER TABLE school_half_day_leaves
  ADD CONSTRAINT school_half_day_leaves_student_id_fkey
  FOREIGN KEY (student_id) REFERENCES school_students(id) ON DELETE CASCADE;

NOTIFY pgrst, 'reload schema';