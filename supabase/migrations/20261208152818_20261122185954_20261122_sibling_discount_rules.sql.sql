CREATE TABLE IF NOT EXISTS public.school_fee_discount_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sibling_order integer NOT NULL,
  discount_percentage numeric(5,2) NOT NULL,
  label text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_discount_rules_order_check CHECK (sibling_order >= 2 AND sibling_order <= 20),
  CONSTRAINT school_fee_discount_rules_percentage_check CHECK (discount_percentage >= 0 AND discount_percentage <= 100)
);

CREATE UNIQUE INDEX IF NOT EXISTS school_fee_discount_rules_order_key
  ON public.school_fee_discount_rules (sibling_order);

ALTER TABLE public.school_fee_discount_rules ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_fee_discount_rules TO authenticated;

DROP POLICY IF EXISTS "school_fee_discount_rules_select_staff" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_select_staff"
ON public.school_fee_discount_rules FOR SELECT
TO authenticated
USING (public.is_fee_staff());

DROP POLICY IF EXISTS "school_fee_discount_rules_insert_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_insert_admin"
ON public.school_fee_discount_rules FOR INSERT
TO authenticated
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "school_fee_discount_rules_update_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_update_admin"
ON public.school_fee_discount_rules FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "school_fee_discount_rules_delete_admin" ON public.school_fee_discount_rules;
CREATE POLICY "school_fee_discount_rules_delete_admin"
ON public.school_fee_discount_rules FOR DELETE
TO authenticated
USING (public.is_admin());

INSERT INTO public.school_fee_discount_rules (sibling_order, discount_percentage, label)
VALUES
  (2, 10, 'Second child'),
  (3, 15, 'Third child'),
  (4, 20, 'Fourth child onwards')
ON CONFLICT (sibling_order) DO NOTHING;

ALTER TABLE public.school_students
  ADD COLUMN IF NOT EXISTS sibling_discount_percentage numeric(5,2);

COMMENT ON COLUMN public.school_students.sibling_discount_percentage IS
  'The sibling discount percentage granted to this student, taken from the family group they belong to. Null means no sibling discount was applied.';