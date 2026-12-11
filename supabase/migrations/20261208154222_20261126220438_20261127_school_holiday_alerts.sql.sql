-- ---------------------------------------------------------------------------
-- 1. A notice can be for the whole school, not only one student
-- ---------------------------------------------------------------------------
ALTER TABLE public.school_portal_notifications
  ALTER COLUMN student_id DROP NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_portal_notifications'
      AND column_name = 'audience'
  ) THEN
    ALTER TABLE public.school_portal_notifications ADD COLUMN audience text;
  END IF;
END $$;

ALTER TABLE public.school_portal_notifications
  DROP CONSTRAINT IF EXISTS school_portal_notifications_audience_check;
ALTER TABLE public.school_portal_notifications
  ADD CONSTRAINT school_portal_notifications_audience_check
  CHECK (audience IS NULL OR audience IN ('all', 'staff', 'parents', 'students'));

-- One school-wide notice per notice type per date. A NULL student_id never collides in
-- the per-student index, so this partial index is what enforces "once per date" for
-- notices that are addressed to everybody.
CREATE UNIQUE INDEX IF NOT EXISTS school_portal_notifications_broadcast_day_key
  ON public.school_portal_notifications (notification_type, attendance_date)
  WHERE student_id IS NULL;

GRANT UPDATE (audience) ON public.school_portal_notifications TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. Every signed-in account can read the school-wide notices
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Signed-in users can read school-wide notices" ON public.school_portal_notifications;
CREATE POLICY "Signed-in users can read school-wide notices"
ON public.school_portal_notifications FOR SELECT
TO authenticated
USING (student_id IS NULL);

-- ---------------------------------------------------------------------------
-- 3. Publishing a holiday notice — once per date, staff only
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.publish_holiday_notice(
  p_holiday_date date,
  p_title text,
  p_body text,
  p_audience text DEFAULT 'all'
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_audience text := COALESCE(NULLIF(TRIM(p_audience), ''), 'all');
  v_title text := COALESCE(NULLIF(TRIM(p_title), ''), 'School holiday');
  v_body text := COALESCE(NULLIF(TRIM(p_body), ''), 'The school will remain closed.');
  v_inserted integer := 0;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Only school staff can publish a holiday notice.';
  END IF;

  IF p_holiday_date IS NULL THEN
    RAISE EXCEPTION 'A holiday notice needs a date.';
  END IF;

  IF v_audience NOT IN ('all', 'staff', 'parents', 'students') THEN
    RAISE EXCEPTION 'Unknown audience: %', v_audience;
  END IF;

  INSERT INTO public.school_portal_notifications
    (student_id, notification_type, title, body, attendance_date, audience, created_by)
  VALUES
    (NULL, 'holiday', v_title, v_body, p_holiday_date, v_audience, auth.uid())
  ON CONFLICT (notification_type, attendance_date) WHERE student_id IS NULL DO NOTHING;

  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  RETURN v_inserted;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.publish_holiday_notice(date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.publish_holiday_notice(date, text, text, text) TO authenticated;
