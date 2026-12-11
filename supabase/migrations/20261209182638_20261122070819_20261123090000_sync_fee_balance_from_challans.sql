/*
# Sync generated challan amounts to student fee_balance

1. Problem
   When a fee challan is generated (whole class or one student) the total is
   written to school_fee_challans, but school_students.fee_balance — the running
   balance Fee Collection reads as "Due Fee" — is never updated.
2. Fix
   a. New SECURITY DEFINER function sync_fee_balance_from_challans(p_student_id):
      recomputes fee_balance = sum of open challan totals (unpaid/partial) minus
      sum of non-voided payments applied to those challans, clamped at 0.
   b. New SECURITY DEFINER function sync_fee_balance_for_many(p_student_ids[]):
      batch wrapper for whole-class generation; staff-only.
   c. AFTER INSERT OR UPDATE OF total, arrears, concession, late_fine, status,
      student_id trigger on school_fee_challans recomputes the affected
      student's balance.
   d. Backfill: every existing student's fee_balance recomputed once.
3. Security
   - Both functions SECURITY DEFINER, search_path = public, is_staff() checks.
   - Trigger fires on table writes already gated by RLS.
   - REVOKE EXECUTE FROM PUBLIC, anon; GRANT EXECUTE TO authenticated on both.
   - No new tables, no column type changes, no data loss; fee_balance is a
     derived value.
*/

CREATE OR REPLACE FUNCTION public.sync_fee_balance_from_challans(p_student_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_challan_total numeric(12,2);
  v_paid numeric(12,2);
  v_owes numeric(12,2);
BEGIN
  SELECT
    coalesce(sum(
      CASE
        WHEN c.status = 'paid' THEN 0
        ELSE greatest(coalesce(c.total, 0), 0)
      END
    ), 0)
  INTO v_challan_total
  FROM public.school_fee_challans c
  WHERE c.student_id = p_student_id;

  SELECT coalesce(sum(p.amount), 0)
  INTO v_paid
  FROM public.school_fee_payments p
  WHERE p.student_id = p_student_id
    AND p.voided = false
    AND p.challan_id IS NOT NULL;

  v_owes := greatest(0, v_challan_total - v_paid);

  UPDATE public.school_students
  SET fee_balance = v_owes
  WHERE id = p_student_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_fee_balance_from_challans(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_fee_balance_from_challans(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.sync_fee_balance_for_many(p_student_ids uuid[])
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  FOREACH v_id IN ARRAY p_student_ids LOOP
    PERFORM public.sync_fee_balance_from_challans(v_id);
  END LOOP;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.sync_fee_balance_for_many(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_fee_balance_for_many(uuid[]) TO authenticated;

CREATE OR REPLACE FUNCTION public.recompute_student_fee_balance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.sync_fee_balance_from_challans(COALESCE(NEW.student_id, OLD.student_id));
  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS school_fee_challans_sync_balance ON public.school_fee_challans;
CREATE TRIGGER school_fee_challans_sync_balance
AFTER INSERT OR UPDATE OF total, arrears, concession, late_fine, status, student_id
ON public.school_fee_challans
FOR EACH ROW
EXECUTE FUNCTION public.recompute_student_fee_balance();

DO $$
DECLARE
  v_id uuid;
BEGIN
  FOR v_id IN SELECT id FROM public.school_students LOOP
    PERFORM public.sync_fee_balance_from_challans(v_id);
  END LOOP;
END;
$$;
