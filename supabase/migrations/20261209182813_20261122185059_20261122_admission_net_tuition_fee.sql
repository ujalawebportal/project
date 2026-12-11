/*
# Store the calculated actual (net) tuition fee on each student

1. Purpose
   The admission form's "Other Info" tab works out the tuition fee a family
   actually pays each month: the class tuition fee from the Fee Structure, minus
   any concession recorded for that student. This migration stores that figure so
   it can be read back later without recalculating.
2. Modified Tables
   - school_students: net_tuition_fee (numeric(12,2), nullable) — the tuition fee
     after the student's concession is deducted. Derived only from tuition_fee and
     fee_concession_amount; deliberately excludes lab, transport, admission/misc
     and exam fees, which belong to the challan.
3. Backfill
   Existing rows with a tuition fee get net_tuition_fee = tuition_fee -
   fee_concession_amount, never below zero, only where still null. Additive only.
4. Security
   No policy or grant changes; the new column is covered by the existing grants
   and policies on school_students.
5. Notes
   The application writes this column on every student save so it cannot drift.
*/

ALTER TABLE school_students
  ADD COLUMN IF NOT EXISTS net_tuition_fee numeric(12,2);

COMMENT ON COLUMN school_students.net_tuition_fee IS
  'Monthly tuition fee after the student concession is deducted (tuition_fee - fee_concession_amount, minimum 0). Excludes lab, transport, admission/misc and exam fees.';

UPDATE school_students
SET net_tuition_fee = GREATEST(0, COALESCE(tuition_fee, 0) - COALESCE(fee_concession_amount, 0))
WHERE tuition_fee IS NOT NULL
  AND net_tuition_fee IS NULL;
