/*
# Half-day gate passes — close the family privacy gap

## 1. Problem
`school_half_day_leaves` carried a single SELECT policy, `staff_select_half_day_leaves`,
whose predicate was `true` and whose role was `authenticated`. Every signed-in account
could therefore read every other family's gate pass rows — including the receiver's
name, the receiver's CNIC and the receiver's photo. Once the Student / Parent portal
started showing a child's own gate passes, that policy became a real leak of other
people's identity documents.

## 2. Change
The single blanket SELECT policy is replaced by two:

- `half_day_leaves_select_staff` — school staff (`is_staff()`) keep reading every row,
  exactly as before.
- `half_day_leaves_select_family` — a portal account may read only the passes raised for
  a student it is linked to through `parent_student_links`, or for its own student
  record. This is the same ownership test already used for attendance and fee challans.

The INSERT policy (`staff_insert_half_day_leaves`) is untouched, so the gate pass desk
keeps working for the office and for teachers.

## 3. Notes
- No table, column or row is created, changed or deleted.
- Both policies are dropped before creation, so the migration is safe to re-run.
- `is_staff()` and `own_student_id()` already exist and are reused unchanged.
*/

DROP POLICY IF EXISTS "staff_select_half_day_leaves" ON public.school_half_day_leaves;
DROP POLICY IF EXISTS "half_day_leaves_select_staff" ON public.school_half_day_leaves;
DROP POLICY IF EXISTS "half_day_leaves_select_family" ON public.school_half_day_leaves;

CREATE POLICY "half_day_leaves_select_staff"
ON public.school_half_day_leaves FOR SELECT
TO authenticated
USING (is_staff());

CREATE POLICY "half_day_leaves_select_family"
ON public.school_half_day_leaves FOR SELECT
TO authenticated
USING (
  student_id = own_student_id()
  OR EXISTS (
    SELECT 1 FROM parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_half_day_leaves.student_id
  )
);
