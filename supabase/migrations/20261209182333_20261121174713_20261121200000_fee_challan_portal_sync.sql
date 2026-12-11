/*
# Sync fee challans to the Student Portal and alert parents

1. New column on `school_portal_notifications`
   - `challan_id` (uuid, nullable, FK to school_fee_challans.id on delete cascade).
2. Duplicate prevention
   - Unique index `school_portal_notifications_challan_key` on `challan_id`
     (NULLs ignored, so existing attendance notices are unaffected).
3. New trigger and function
   - `public.notify_parent_of_fee_challan()`: SECURITY DEFINER trigger on
     school_fee_challans AFTER INSERT / UPDATE of total or due date; writes one
     notice per challan, upserting in place; skips zero-total challans.
4. Read access added
   - school_fee_challans: students can read their own challans; parents the
     challans of linked children.
   - school_payment_settings: signed-in users can read (printed on challans);
     editing stays admin-only.
5. One-time backfill
   - Notices created for existing challans with an amount to pay.
6. Security
   - Trigger function EXECUTE revoked from PUBLIC, anon, authenticated.
   - Policies scope via auth.uid() and own_student_id(), never client input.
7. Notes
   - Idempotent: IF NOT EXISTS column/index, CREATE OR REPLACE function,
     DROP POLICY IF EXISTS before create.
*/

ALTER TABLE public.school_portal_notifications
  ADD COLUMN IF NOT EXISTS challan_id uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'school_portal_notifications_challan_id_fkey'
  ) THEN
    ALTER TABLE public.school_portal_notifications
      ADD CONSTRAINT school_portal_notifications_challan_id_fkey
      FOREIGN KEY (challan_id) REFERENCES public.school_fee_challans(id) ON DELETE CASCADE;
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS school_portal_notifications_challan_key
  ON public.school_portal_notifications (challan_id);

CREATE OR REPLACE FUNCTION public.notify_parent_of_fee_challan()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_month_label text;
  v_title text;
  v_body text;
BEGIN
  IF coalesce(NEW.total, 0) <= 0 THEN
    RETURN NEW;
  END IF;

  IF NEW.month ~ '^[0-9]{4}-[0-9]{2}$' THEN
    v_month_label := trim(to_char(to_date(NEW.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
  ELSE
    v_month_label := coalesce(nullif(btrim(NEW.month), ''), 'this month');
  END IF;

  v_title := 'Fee challan for ' || v_month_label;
  v_body := format(
    'A fee challan of Rs %s for %s has been issued for %s. Please pay by %s.%s',
    to_char(NEW.total, 'FM999,999,999'),
    v_month_label,
    NEW.student_name,
    to_char(NEW.due_date, 'DD Mon YYYY'),
    CASE
      WHEN coalesce(btrim(NEW.challan_number), '') = '' THEN ''
      ELSE ' Challan no. ' || NEW.challan_number || '.'
    END
  );

  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, challan_id, created_by
  )
  VALUES (
    NEW.student_id, 'fee_challan', v_title, v_body, NULL, NEW.id, coalesce(NEW.created_by, auth.uid())
  )
  ON CONFLICT (challan_id) DO UPDATE
    SET title = EXCLUDED.title,
        body = EXCLUDED.body,
        student_id = EXCLUDED.student_id;

  RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION public.notify_parent_of_fee_challan() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS school_fee_challans_notify_parent ON public.school_fee_challans;
CREATE TRIGGER school_fee_challans_notify_parent
AFTER INSERT OR UPDATE OF total, due_date ON public.school_fee_challans
FOR EACH ROW EXECUTE FUNCTION public.notify_parent_of_fee_challan();

DROP POLICY IF EXISTS "Students and parents can read their challans" ON public.school_fee_challans;
CREATE POLICY "Students and parents can read their challans"
ON public.school_fee_challans FOR SELECT
TO authenticated
USING (
  school_fee_challans.student_id = public.own_student_id()
  OR EXISTS (
    SELECT 1 FROM public.parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_fee_challans.student_id
  )
);

DROP POLICY IF EXISTS "Signed-in users can read payment settings" ON public.school_payment_settings;
CREATE POLICY "Signed-in users can read payment settings"
ON public.school_payment_settings FOR SELECT
TO authenticated
USING (true);

INSERT INTO public.school_portal_notifications (
  student_id, notification_type, title, body, attendance_date, challan_id, created_by
)
SELECT
  c.student_id,
  'fee_challan',
  'Fee challan for ' || CASE
    WHEN c.month ~ '^[0-9]{4}-[0-9]{2}$'
      THEN trim(to_char(to_date(c.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'))
    ELSE coalesce(nullif(btrim(c.month), ''), 'this month')
  END,
  format(
    'A fee challan of Rs %s for %s has been issued for %s. Please pay by %s.%s',
    to_char(c.total, 'FM999,999,999'),
    CASE
      WHEN c.month ~ '^[0-9]{4}-[0-9]{2}$'
        THEN trim(to_char(to_date(c.month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'))
      ELSE coalesce(nullif(btrim(c.month), ''), 'this month')
    END,
    c.student_name,
    to_char(c.due_date, 'DD Mon YYYY'),
    CASE
      WHEN coalesce(btrim(c.challan_number), '') = '' THEN ''
      ELSE ' Challan no. ' || c.challan_number || '.'
    END
  ),
  NULL,
  c.id,
  c.created_by
FROM public.school_fee_challans c
WHERE coalesce(c.total, 0) > 0
ON CONFLICT (challan_id) DO NOTHING;
