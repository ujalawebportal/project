CREATE TABLE IF NOT EXISTS public.school_homework_alerts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id uuid NOT NULL REFERENCES public.school_homework(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  class_name text,
  section_name text,
  parent_phone text,
  homework_date date NOT NULL DEFAULT CURRENT_DATE,
  language text NOT NULL DEFAULT 'English',
  message_body text,
  attachment_url text,
  status text NOT NULL DEFAULT 'queued',
  sent_at timestamptz,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_alerts_language_check CHECK (language IN ('English', 'Urdu')),
  CONSTRAINT school_homework_alerts_status_check CHECK (status IN ('queued', 'sent'))
);
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_alerts_key
  ON public.school_homework_alerts (homework_id, student_id);
CREATE INDEX IF NOT EXISTS school_homework_alerts_status_idx
  ON public.school_homework_alerts (status);
CREATE INDEX IF NOT EXISTS school_homework_alerts_date_idx
  ON public.school_homework_alerts (homework_date DESC);
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'school_portal_notifications'
      AND column_name = 'homework_id'
  ) THEN
    ALTER TABLE public.school_portal_notifications
      ADD COLUMN homework_id uuid REFERENCES public.school_homework(id) ON DELETE SET NULL;
  END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS school_portal_notifications_homework_key
  ON public.school_portal_notifications (student_id, notification_type, homework_id)
  WHERE homework_id IS NOT NULL;
DO $$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.school_notice_templates'::regclass
      AND contype = 'c'
      AND (pg_get_constraintdef(oid) LIKE '%fee_clearance_reminder%'
           OR conname = 'school_notice_templates_notice_type_check')
  LOOP
    EXECUTE format('ALTER TABLE public.school_notice_templates DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE public.school_notice_templates
  ADD CONSTRAINT school_notice_templates_notice_type_check
  CHECK (notice_type ~ '^[a-z][a-z0-9_]{0,40}$');
INSERT INTO public.school_notice_templates (notice_type, language, template_text)
VALUES
  (
    'homework_alert',
    'English',
    'Dear Parent or Guardian, {student_name} of {class} has been given new homework in {subject}: {title}. Please make sure it is completed and handed in by {due_date}. — {school_name}'
  ),
  (
    'homework_alert',
    'Urdu',
    'محترم والدین، {student_name} ({class}) کو {subject} میں نیا ہوم ورک دیا گیا ہے: {title}۔ براہِ کرم اسے {due_date} تک مکمل کر کے جمع کرائیں۔ — {school_name}'
  )
ON CONFLICT (notice_type, language) DO NOTHING;
DO $$
DECLARE c record;
BEGIN
  FOR c IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.school_sms_log'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%message_type%'
  LOOP
    EXECUTE format('ALTER TABLE public.school_sms_log DROP CONSTRAINT %I', c.conname);
  END LOOP;
END $$;
ALTER TABLE public.school_sms_log
  ADD CONSTRAINT school_sms_log_message_type_check
  CHECK (message_type IN ('absentee_alert', 'leave_alert', 'late_alert', 'fee_reminder', 'homework_alert'));
CREATE OR REPLACE FUNCTION public.school_homework_notify_parents()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_language text;
  v_template text;
  v_class text;
  v_due text;
  v_title text;
  v_body text;
  v_school text;
  v_phone text;
  v_student record;
BEGIN
  -- Only a row that has just become published notifies anyone.
  IF NEW.status <> 'published' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status = 'published' THEN
    RETURN NEW;
  END IF;
  SELECT CASE WHEN s.language = 'Urdu' THEN 'Urdu' ELSE 'English' END
  INTO v_language
  FROM public.school_absentee_settings s
  WHERE s.id = 'default';
  v_language := COALESCE(v_language, 'English');
  SELECT t.template_text INTO v_template
  FROM public.school_notice_templates t
  WHERE t.notice_type = 'homework_alert'
    AND t.language = v_language;
  IF v_template IS NULL OR btrim(v_template) = '' THEN
    v_template := CASE WHEN v_language = 'Urdu'
      THEN 'محترم والدین، {student_name} ({class}) کو {subject} میں نیا ہوم ورک دیا گیا ہے: {title}۔ — {school_name}'
      ELSE 'Dear Parent or Guardian, {student_name} of {class} has been given new homework in {subject}: {title}. — {school_name}'
    END;
  END IF;
  v_school := CASE WHEN v_language = 'Urdu' THEN 'اجالا پبلک اسکول' ELSE 'Ujala Public School' END;
  v_class := NEW.class_name || CASE WHEN COALESCE(btrim(NEW.section_name), '') = '' THEN '' ELSE ' · Section ' || NEW.section_name END;
  v_due := CASE
    WHEN NEW.due_date IS NULL THEN CASE WHEN v_language = 'Urdu' THEN 'اگلے اسکول دن' ELSE 'the next school day' END
    ELSE to_char(NEW.due_date, 'DD Mon YYYY')
  END;
  v_title := CASE WHEN v_language = 'Urdu'
    THEN 'نیا ہوم ورک: ' || NEW.subject_name
    ELSE 'New homework: ' || NEW.subject_name
  END;
  FOR v_student IN
    SELECT s.id,
           s.full_name,
           COALESCE(NULLIF(btrim(s.whatsapp_number), ''), NULLIF(btrim(s.messaging_number), ''),
                    NULLIF(btrim(s.father_contact_number), ''), NULLIF(btrim(s.guardian_phone), ''),
                    NULLIF(btrim(s.mother_number), '')) AS raw_phone
    FROM public.school_students s
    WHERE s.status = 'active'
      AND lower(btrim(s.class_name)) = lower(btrim(NEW.class_name))
      AND lower(btrim(s.section_name)) = lower(btrim(NEW.section_name))
      -- Homework follows the same fee rule as the portal and the school assistant.
      AND COALESCE(s.fee_balance, 0) <= 0
  LOOP
    v_body := replace(replace(v_template, '{{', '{'), '}}', '}');
    v_body := replace(v_body, '{student_name}', v_student.full_name);
    v_body := replace(v_body, '{class}', v_class);
    v_body := replace(v_body, '{subject}', NEW.subject_name);
    v_body := replace(v_body, '{title}', NEW.title);
    v_body := replace(v_body, '{date}', to_char(NEW.homework_date, 'DD Mon YYYY'));
    v_body := replace(v_body, '{due_date}', v_due);
    v_body := replace(v_body, '{school_name}', v_school);
    v_phone := NULL;
    IF v_student.raw_phone IS NOT NULL THEN
      v_phone := regexp_replace(v_student.raw_phone, '\D', '', 'g');
      IF v_phone LIKE '00%' THEN
        v_phone := substr(v_phone, 3);
      END IF;
      IF v_phone LIKE '920%' THEN
        v_phone := '92' || substr(v_phone, 4);
      ELSIF v_phone LIKE '0%' THEN
        v_phone := '92' || substr(v_phone, 2);
      END IF;
      IF v_phone = '' THEN
        v_phone := NULL;
      END IF;
    END IF;
    INSERT INTO public.school_portal_notifications
      (student_id, notification_type, title, body, attendance_date, created_by, attachment_url, homework_id)
    VALUES
      (v_student.id, 'homework', v_title, v_body, NULL, COALESCE(NEW.assigned_by, auth.uid()), NEW.attachment_url, NEW.id)
    ON CONFLICT (student_id, notification_type, homework_id) WHERE homework_id IS NOT NULL DO NOTHING;
    INSERT INTO public.school_homework_alerts
      (homework_id, student_id, student_name, class_name, section_name, parent_phone,
       homework_date, language, message_body, attachment_url, created_by)
    VALUES
      (NEW.id, v_student.id, v_student.full_name, NEW.class_name, NEW.section_name, v_phone,
       NEW.homework_date, v_language, v_body, NEW.attachment_url, COALESCE(NEW.assigned_by, auth.uid()))
    ON CONFLICT (homework_id, student_id) DO NOTHING;
  END LOOP;
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.school_homework_notify_parents() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS school_homework_notify_parents_trg ON public.school_homework;
CREATE TRIGGER school_homework_notify_parents_trg
  AFTER INSERT OR UPDATE ON public.school_homework
  FOR EACH ROW EXECUTE FUNCTION public.school_homework_notify_parents();
ALTER TABLE public.school_homework_alerts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_homework_alerts FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework_alerts TO authenticated;
DROP POLICY IF EXISTS "Staff can read homework alerts" ON public.school_homework_alerts;
CREATE POLICY "Staff can read homework alerts"
ON public.school_homework_alerts FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Teachers can add homework alerts" ON public.school_homework_alerts;
CREATE POLICY "Teachers can add homework alerts"
ON public.school_homework_alerts FOR INSERT
TO authenticated
WITH CHECK (is_exam_staff());
DROP POLICY IF EXISTS "Staff can update homework alerts" ON public.school_homework_alerts;
CREATE POLICY "Staff can update homework alerts"
ON public.school_homework_alerts FOR UPDATE
TO authenticated
USING (is_staff())
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "Staff can remove homework alerts" ON public.school_homework_alerts;
CREATE POLICY "Staff can remove homework alerts"
ON public.school_homework_alerts FOR DELETE
TO authenticated
USING (is_staff());


CREATE TABLE IF NOT EXISTS public.school_homework_views (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  homework_id uuid NOT NULL REFERENCES public.school_homework(id) ON DELETE CASCADE,
  user_id uuid NOT NULL DEFAULT auth.uid(),
  seen_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_homework_views_key UNIQUE (homework_id, user_id)
);
CREATE INDEX IF NOT EXISTS school_homework_views_user_idx
  ON public.school_homework_views (user_id);
CREATE OR REPLACE FUNCTION public.staff_directory()
RETURNS TABLE(id uuid, full_name text, role text)
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT p.id, p.full_name, p.role
  FROM public.user_profiles p
  WHERE public.is_staff()
    AND p.status = 'active'
    AND p.role IN ('admin', 'teacher', 'office_assistant', 'accountant')
  ORDER BY p.full_name;
$function$;
REVOKE EXECUTE ON FUNCTION public.staff_directory() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.staff_directory() TO authenticated;
ALTER TABLE public.school_homework_views ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_homework_views FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_homework_views TO authenticated;
DROP POLICY IF EXISTS "Staff can read homework views" ON public.school_homework_views;
CREATE POLICY "Staff can read homework views"
ON public.school_homework_views FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Staff can record their own homework view" ON public.school_homework_views;
CREATE POLICY "Staff can record their own homework view"
ON public.school_homework_views FOR INSERT
TO authenticated
WITH CHECK (is_staff() AND user_id = auth.uid());
DROP POLICY IF EXISTS "Staff can update their own homework view" ON public.school_homework_views;
CREATE POLICY "Staff can update their own homework view"
ON public.school_homework_views FOR UPDATE
TO authenticated
USING (is_staff() AND user_id = auth.uid())
WITH CHECK (is_staff() AND user_id = auth.uid());
DROP POLICY IF EXISTS "Staff can remove their own homework view" ON public.school_homework_views;
CREATE POLICY "Staff can remove their own homework view"
ON public.school_homework_views FOR DELETE
TO authenticated
USING (is_staff() AND user_id = auth.uid());


ALTER TABLE public.school_homework_alerts
  ADD COLUMN IF NOT EXISTS alert_kind text NOT NULL DEFAULT 'assigned';
ALTER TABLE public.school_homework_alerts
  ADD COLUMN IF NOT EXISTS reminder_days_before integer;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.school_homework_alerts'::regclass
      AND conname = 'school_homework_alerts_kind_check'
  ) THEN
    ALTER TABLE public.school_homework_alerts
      ADD CONSTRAINT school_homework_alerts_kind_check
      CHECK (alert_kind IN ('assigned', 'reminder'));
  END IF;
END $$;
DROP INDEX IF EXISTS public.school_homework_alerts_key;
CREATE UNIQUE INDEX IF NOT EXISTS school_homework_alerts_key
  ON public.school_homework_alerts (homework_id, student_id, alert_kind);
CREATE INDEX IF NOT EXISTS school_homework_alerts_kind_idx
  ON public.school_homework_alerts (alert_kind, status);
DO $$
DECLARE
  v_name text;
BEGIN
  FOR v_name IN
    SELECT con.conname
    FROM pg_constraint con
    JOIN pg_class c ON c.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'school_notice_templates'
      AND con.contype = 'c'
      AND (pg_get_constraintdef(con.oid) LIKE '%homework_alert%' OR pg_get_constraintdef(con.oid) LIKE '%fee_clearance_reminder%' OR con.conname = 'school_notice_templates_notice_type_check')
  LOOP
    EXECUTE format('ALTER TABLE public.school_notice_templates DROP CONSTRAINT %I', v_name);
  END LOOP;
END $$;
ALTER TABLE public.school_notice_templates
  ADD CONSTRAINT school_notice_templates_notice_type_check
  CHECK (notice_type ~ '^[a-z][a-z0-9_]{0,40}$');
DO $$
DECLARE
  v_name text;
BEGIN
  FOR v_name IN
    SELECT con.conname
    FROM pg_constraint con
    JOIN pg_class c ON c.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'school_sms_log'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) LIKE '%homework_alert%'
  LOOP
    EXECUTE format('ALTER TABLE public.school_sms_log DROP CONSTRAINT %I', v_name);
  END LOOP;
END $$;
ALTER TABLE public.school_sms_log
  ADD CONSTRAINT school_sms_log_message_type_check
  CHECK (message_type IN (
    'absentee_alert', 'leave_alert', 'late_alert',
    'fee_reminder', 'homework_alert', 'homework_reminder'
  ));
INSERT INTO public.school_notice_templates (notice_type, language, template_text)
VALUES
  ('homework_reminder', 'English',
   'Reminder: {student_name} of {class} has homework in {subject} — {title}. It must be handed in by {due_date}. — {school_name}'),
  ('homework_reminder', 'Urdu',
   'یاد دہانی: {student_name} ({class}) کا {subject} کا ہوم ورک — {title} — {due_date} تک جمع کرانا ہے۔ — {school_name}')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.school_homework_notify_parents()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_language text;
  v_template text;
  v_class text;
  v_due text;
  v_title text;
  v_body text;
  v_school text;
  v_phone text;
  v_student record;
BEGIN
  -- Only a row that has just become published notifies anyone.
  IF NEW.status <> 'published' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status = 'published' THEN
    RETURN NEW;
  END IF;
  SELECT CASE WHEN s.language = 'Urdu' THEN 'Urdu' ELSE 'English' END
  INTO v_language
  FROM public.school_absentee_settings s
  WHERE s.id = 'default';
  v_language := COALESCE(v_language, 'English');
  SELECT t.template_text INTO v_template
  FROM public.school_notice_templates t
  WHERE t.notice_type = 'homework_alert'
    AND t.language = v_language;
  IF v_template IS NULL OR btrim(v_template) = '' THEN
    v_template := CASE WHEN v_language = 'Urdu'
      THEN 'محترم والدین، {student_name} ({class}) کو {subject} میں نیا ہوم ورک دیا گیا ہے: {title}۔ — {school_name}'
      ELSE 'Dear Parent or Guardian, {student_name} of {class} has been given new homework in {subject}: {title}. — {school_name}'
    END;
  END IF;
  v_school := CASE WHEN v_language = 'Urdu' THEN 'اجالا پبلک اسکول' ELSE 'Ujala Public School' END;
  v_class := NEW.class_name || CASE WHEN COALESCE(btrim(NEW.section_name), '') = '' THEN '' ELSE ' · Section ' || NEW.section_name END;
  v_due := CASE
    WHEN NEW.due_date IS NULL THEN CASE WHEN v_language = 'Urdu' THEN 'اگلے اسکول دن' ELSE 'the next school day' END
    ELSE to_char(NEW.due_date, 'DD Mon YYYY')
  END;
  v_title := CASE WHEN v_language = 'Urdu'
    THEN 'نیا ہوم ورک: ' || NEW.subject_name
    ELSE 'New homework: ' || NEW.subject_name
  END;
  FOR v_student IN
    SELECT s.id,
           s.full_name,
           COALESCE(NULLIF(btrim(s.whatsapp_number), ''), NULLIF(btrim(s.messaging_number), ''),
                    NULLIF(btrim(s.father_contact_number), ''), NULLIF(btrim(s.guardian_phone), ''),
                    NULLIF(btrim(s.mother_number), '')) AS raw_phone
    FROM public.school_students s
    WHERE s.status = 'active'
      AND lower(btrim(s.class_name)) = lower(btrim(NEW.class_name))
      AND lower(btrim(s.section_name)) = lower(btrim(NEW.section_name))
      -- Homework follows the same fee rule as the portal and the school assistant.
      AND COALESCE(s.fee_balance, 0) <= 0
  LOOP
    v_body := replace(replace(v_template, '{{', '{'), '}}', '}');
    v_body := replace(v_body, '{student_name}', v_student.full_name);
    v_body := replace(v_body, '{class}', v_class);
    v_body := replace(v_body, '{subject}', NEW.subject_name);
    v_body := replace(v_body, '{title}', NEW.title);
    v_body := replace(v_body, '{date}', to_char(NEW.homework_date, 'DD Mon YYYY'));
    v_body := replace(v_body, '{due_date}', v_due);
    v_body := replace(v_body, '{school_name}', v_school);
    v_phone := NULL;
    IF v_student.raw_phone IS NOT NULL THEN
      v_phone := regexp_replace(v_student.raw_phone, '\D', '', 'g');
      IF v_phone LIKE '00%' THEN
        v_phone := substr(v_phone, 3);
      END IF;
      IF v_phone LIKE '920%' THEN
        v_phone := '92' || substr(v_phone, 4);
      ELSIF v_phone LIKE '0%' THEN
        v_phone := '92' || substr(v_phone, 2);
      END IF;
      IF v_phone = '' THEN
        v_phone := NULL;
      END IF;
    END IF;
    INSERT INTO public.school_portal_notifications
      (student_id, notification_type, title, body, attendance_date, created_by, attachment_url, homework_id)
    VALUES
      (v_student.id, 'homework', v_title, v_body, NULL, COALESCE(NEW.assigned_by, auth.uid()), NEW.attachment_url, NEW.id)
    ON CONFLICT (student_id, notification_type, homework_id) WHERE homework_id IS NOT NULL DO NOTHING;
    INSERT INTO public.school_homework_alerts
      (homework_id, student_id, student_name, class_name, section_name, parent_phone,
       homework_date, language, message_body, attachment_url, created_by, alert_kind)
    VALUES
      (NEW.id, v_student.id, v_student.full_name, NEW.class_name, NEW.section_name, v_phone,
       NEW.homework_date, v_language, v_body, NEW.attachment_url, COALESCE(NEW.assigned_by, auth.uid()), 'assigned')
    ON CONFLICT (homework_id, student_id, alert_kind) DO NOTHING;
  END LOOP;
  RETURN NEW;
END;
$function$;
CREATE OR REPLACE FUNCTION public.run_homework_deadline_reminders(p_days integer DEFAULT 1)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_language text;
  v_template text;
  v_school text;
  v_class text;
  v_due text;
  v_title text;
  v_body text;
  v_phone text;
  v_hw record;
  v_student record;
  v_prepared integer := 0;
  v_inserted integer;
BEGIN
  -- A scheduled run arrives with no signed-in user; staff may also run it on demand.
  IF auth.uid() IS NOT NULL AND NOT public.is_staff() THEN
    RAISE EXCEPTION 'Only staff can prepare homework reminders.';
  END IF;
  IF p_days IS NULL OR p_days < 0 OR p_days > 14 THEN
    RAISE EXCEPTION 'Choose between 0 and 14 days before the hand-in date.';
  END IF;
  SELECT CASE WHEN s.language = 'Urdu' THEN 'Urdu' ELSE 'English' END
  INTO v_language
  FROM public.school_absentee_settings s
  WHERE s.id = 'default';
  v_language := COALESCE(v_language, 'English');
  SELECT t.template_text INTO v_template
  FROM public.school_notice_templates t
  WHERE t.notice_type = 'homework_reminder'
    AND t.language = v_language;
  IF v_template IS NULL OR btrim(v_template) = '' THEN
    v_template := CASE WHEN v_language = 'Urdu'
      THEN 'یاد دہانی: {student_name} ({class}) کا {subject} کا ہوم ورک — {title} — {due_date} تک جمع کرانا ہے۔ — {school_name}'
      ELSE 'Reminder: {student_name} of {class} has homework in {subject} — {title}. It must be handed in by {due_date}. — {school_name}'
    END;
  END IF;
  v_school := CASE WHEN v_language = 'Urdu' THEN 'اجالا پبلک اسکول' ELSE 'Ujala Public School' END;
  FOR v_hw IN
    SELECT h.id, h.class_name, h.section_name, h.subject_name, h.title,
           h.due_date, h.attachment_url, h.assigned_by
    FROM public.school_homework h
    WHERE h.status = 'published'
      AND h.due_date IS NOT NULL
      AND h.due_date = CURRENT_DATE + p_days
  LOOP
    v_class := v_hw.class_name || CASE WHEN COALESCE(btrim(v_hw.section_name), '') = '' THEN '' ELSE ' · Section ' || v_hw.section_name END;
    v_due := to_char(v_hw.due_date, 'DD Mon YYYY');
    v_title := CASE WHEN v_language = 'Urdu'
      THEN 'ہوم ورک کی یاد دہانی: ' || v_hw.subject_name
      ELSE 'Homework due: ' || v_hw.subject_name
    END;
    FOR v_student IN
      SELECT s.id,
             s.full_name,
             COALESCE(NULLIF(btrim(s.whatsapp_number), ''), NULLIF(btrim(s.messaging_number), ''),
                      NULLIF(btrim(s.father_contact_number), ''), NULLIF(btrim(s.guardian_phone), ''),
                      NULLIF(btrim(s.mother_number), '')) AS raw_phone
      FROM public.school_students s
      WHERE s.status = 'active'
        AND lower(btrim(s.class_name)) = lower(btrim(v_hw.class_name))
        AND lower(btrim(s.section_name)) = lower(btrim(v_hw.section_name))
        -- Homework follows the same fee rule as the portal and the school assistant.
        AND COALESCE(s.fee_balance, 0) <= 0
    LOOP
      v_body := replace(replace(v_template, '{{', '{'), '}}', '}');
      v_body := replace(v_body, '{student_name}', v_student.full_name);
      v_body := replace(v_body, '{class}', v_class);
      v_body := replace(v_body, '{subject}', v_hw.subject_name);
      v_body := replace(v_body, '{title}', v_hw.title);
      v_body := replace(v_body, '{date}', to_char(v_hw.due_date, 'DD Mon YYYY'));
      v_body := replace(v_body, '{due_date}', v_due);
      v_body := replace(v_body, '{school_name}', v_school);
      v_phone := NULL;
      IF v_student.raw_phone IS NOT NULL THEN
        v_phone := regexp_replace(v_student.raw_phone, '\D', '', 'g');
        IF v_phone LIKE '00%' THEN
          v_phone := substr(v_phone, 3);
        END IF;
        IF v_phone LIKE '920%' THEN
          v_phone := '92' || substr(v_phone, 4);
        ELSIF v_phone LIKE '0%' THEN
          v_phone := '92' || substr(v_phone, 2);
        END IF;
        IF v_phone = '' THEN
          v_phone := NULL;
        END IF;
      END IF;
      INSERT INTO public.school_homework_alerts
        (homework_id, student_id, student_name, class_name, section_name, parent_phone,
         homework_date, language, message_body, attachment_url, created_by, alert_kind, reminder_days_before)
      VALUES
        (v_hw.id, v_student.id, v_student.full_name, v_hw.class_name, v_hw.section_name, v_phone,
         CURRENT_DATE, v_language, v_body, v_hw.attachment_url,
         COALESCE(v_hw.assigned_by, auth.uid()), 'reminder', p_days)
      ON CONFLICT (homework_id, student_id, alert_kind) DO NOTHING;
      GET DIAGNOSTICS v_inserted = ROW_COUNT;
      v_prepared := v_prepared + v_inserted;
      INSERT INTO public.school_portal_notifications
        (student_id, notification_type, title, body, attendance_date, created_by, attachment_url, homework_id)
      VALUES
        (v_student.id, 'homework_reminder', v_title, v_body, NULL,
         COALESCE(v_hw.assigned_by, auth.uid()), v_hw.attachment_url, v_hw.id)
      ON CONFLICT (student_id, notification_type, homework_id) WHERE homework_id IS NOT NULL DO NOTHING;
    END LOOP;
  END LOOP;
  RETURN v_prepared;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.run_homework_deadline_reminders(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.run_homework_deadline_reminders(integer) TO authenticated;


ALTER TABLE public.school_fee_adjustments
  ADD COLUMN IF NOT EXISTS entry_date date,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_by uuid,
  ADD COLUMN IF NOT EXISTS remarks text;
UPDATE public.school_fee_adjustments
SET entry_date = COALESCE(entry_date, effective_date, created_at::date)
WHERE entry_date IS NULL;
UPDATE public.school_fee_adjustments
SET updated_at = COALESCE(updated_at, created_at)
WHERE updated_at IS NULL;
ALTER TABLE public.school_fee_adjustments
  ALTER COLUMN entry_date SET DEFAULT CURRENT_DATE,
  ALTER COLUMN entry_date SET NOT NULL,
  ALTER COLUMN updated_at SET DEFAULT now(),
  ALTER COLUMN updated_at SET NOT NULL;
CREATE INDEX IF NOT EXISTS school_fee_adjustments_entry_date_idx
  ON public.school_fee_adjustments (entry_date DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_adjustments_student_idx
  ON public.school_fee_adjustments (student_id, entry_date DESC);
CREATE TABLE IF NOT EXISTS public.school_fee_adjustment_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  adjustment_id uuid NOT NULL REFERENCES public.school_fee_adjustments(id) ON DELETE CASCADE,
  student_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('updated', 'deleted')),
  previous_amount numeric(12,2),
  new_amount numeric(12,2),
  previous_reason text,
  new_reason text,
  previous_entry_date date,
  new_entry_date date,
  changed_by uuid,
  changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_fee_adjustment_history_adjustment_idx
  ON public.school_fee_adjustment_history (adjustment_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_adjustment_history_student_idx
  ON public.school_fee_adjustment_history (student_id, changed_at DESC);
ALTER TABLE public.school_fee_adjustment_history ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_fee_adjustment_history TO authenticated;
DROP POLICY IF EXISTS "fee_adjustment_history_staff_select" ON public.school_fee_adjustment_history;
CREATE POLICY "fee_adjustment_history_staff_select"
ON public.school_fee_adjustment_history FOR SELECT
TO authenticated
USING (public.is_fee_staff());
DROP POLICY IF EXISTS "fee_adjustments_staff_select" ON public.school_fee_adjustments;
CREATE POLICY "fee_adjustments_staff_select"
ON public.school_fee_adjustments FOR SELECT
TO authenticated
USING (public.is_fee_staff());
DROP POLICY IF EXISTS "fee_adjustments_family_select" ON public.school_fee_adjustments;
CREATE POLICY "fee_adjustments_family_select"
ON public.school_fee_adjustments FOR SELECT
TO authenticated
USING (
  student_id = public.own_student_id()
  OR EXISTS (
    SELECT 1 FROM public.parent_student_links psl
    WHERE psl.student_id = school_fee_adjustments.student_id
      AND psl.parent_user_id = auth.uid()
  )
);
CREATE OR REPLACE FUNCTION public.create_fee_adjustment(
  p_student_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_reason text DEFAULT NULL::text,
  p_effective_date date DEFAULT NULL::date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_id uuid;
  v_date date;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_adjustment_type NOT IN ('concession','discount','write_off','correction','scholarship') THEN
    RAISE EXCEPTION 'Invalid adjustment type';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Enter an adjustment amount';
  END IF;
  IF abs(p_amount) > 10000000 THEN
    RAISE EXCEPTION 'That adjustment amount is too large';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  v_date := COALESCE(p_effective_date, CURRENT_DATE);
  INSERT INTO public.school_fee_adjustments
    (student_id, adjustment_type, amount, reason, effective_date, entry_date, created_by)
  VALUES
    (p_student_id, p_adjustment_type, p_amount,
     nullif(btrim(coalesce(p_reason, '')), ''), v_date, v_date, auth.uid())
  RETURNING id INTO v_id;
  PERFORM public.sync_fee_balance_from_challans(p_student_id);
  RETURN v_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.update_fee_adjustment(
  p_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_reason text DEFAULT NULL::text,
  p_entry_date date DEFAULT NULL::date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_old public.school_fee_adjustments;
  v_date date;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_adjustment_type NOT IN ('concession','discount','write_off','correction','scholarship') THEN
    RAISE EXCEPTION 'Invalid adjustment type';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Enter an adjustment amount';
  END IF;
  IF abs(p_amount) > 10000000 THEN
    RAISE EXCEPTION 'That adjustment amount is too large';
  END IF;
  SELECT * INTO v_old FROM public.school_fee_adjustments WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Adjustment not found';
  END IF;
  v_date := COALESCE(p_entry_date, v_old.entry_date, CURRENT_DATE);
  INSERT INTO public.school_fee_adjustment_history
    (adjustment_id, student_id, action,
     previous_amount, new_amount,
     previous_reason, new_reason,
     previous_entry_date, new_entry_date,
     changed_by)
  VALUES
    (v_old.id, v_old.student_id, 'updated',
     v_old.amount, p_amount,
     v_old.reason, nullif(btrim(coalesce(p_reason, '')), ''),
     v_old.entry_date, v_date,
     auth.uid());
  UPDATE public.school_fee_adjustments
  SET adjustment_type = p_adjustment_type,
      amount = p_amount,
      reason = nullif(btrim(coalesce(p_reason, '')), ''),
      remarks = nullif(btrim(coalesce(p_reason, '')), ''),
      entry_date = v_date,
      effective_date = v_date,
      updated_at = now(),
      updated_by = auth.uid()
  WHERE id = p_id;
  PERFORM public.sync_fee_balance_from_challans(v_old.student_id);
  RETURN p_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.delete_fee_adjustment(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_old public.school_fee_adjustments;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  SELECT * INTO v_old FROM public.school_fee_adjustments WHERE id = p_id;
  IF NOT FOUND THEN
    RETURN;
  END IF;
  INSERT INTO public.school_fee_adjustment_history
    (adjustment_id, student_id, action,
     previous_amount, new_amount,
     previous_reason, new_reason,
     previous_entry_date, new_entry_date,
     changed_by)
  VALUES
    (v_old.id, v_old.student_id, 'deleted',
     v_old.amount, NULL,
     v_old.reason, NULL,
     v_old.entry_date, NULL,
     auth.uid());
  DELETE FROM public.school_fee_adjustments WHERE id = p_id;
  PERFORM public.sync_fee_balance_from_challans(v_old.student_id);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.update_fee_adjustment(uuid, text, numeric, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_fee_adjustment(uuid, text, numeric, text, date) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.delete_fee_adjustment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_fee_adjustment(uuid) TO authenticated;


DO $$
DECLARE
  v_constraint text;
BEGIN
  FOR v_constraint IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.school_fee_adjustment_history'::regclass
      AND contype = 'f'
      AND pg_get_constraintdef(oid) ILIKE '%school_fee_adjustments%'
  LOOP
    EXECUTE format('ALTER TABLE public.school_fee_adjustment_history DROP CONSTRAINT %I', v_constraint);
  END LOOP;
END
$$;


REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.school_fee_adjustment_history FROM anon, authenticated;
GRANT SELECT ON public.school_fee_adjustment_history TO authenticated;


CREATE OR REPLACE FUNCTION public.set_institution_logo(p_data_url text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_url text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  v_url := coalesce(btrim(p_data_url), '');
  IF v_url <> '' THEN
    IF v_url !~ '^data:image/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$' THEN
      RAISE EXCEPTION 'Upload a PNG, JPEG or WebP image.';
    END IF;
    IF length(v_url) > 900000 THEN
      RAISE EXCEPTION 'That image is too large.';
    END IF;
  END IF;
  UPDATE public.school_institution_profile
  SET logo_url = v_url, updated_at = now()
  WHERE id = 'default';
  IF NOT FOUND THEN
    INSERT INTO public.school_institution_profile (id, logo_url)
    VALUES ('default', v_url);
  END IF;
  RETURN v_url;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.set_institution_logo(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_institution_logo(text) TO authenticated;


ALTER TABLE public.school_students
  ADD COLUMN IF NOT EXISTS fee_concession_category text;
ALTER TABLE public.school_fee_adjustments
  ADD COLUMN IF NOT EXISTS category text;
ALTER TABLE public.school_fee_adjustment_history
  ADD COLUMN IF NOT EXISTS new_category text;
COMMENT ON COLUMN public.school_students.fee_concession_category IS
  'Named category of the student''s standing reduction: sibling, orphan, scholarship, staff, concession, discount, write_off or other.';
COMMENT ON COLUMN public.school_fee_adjustments.category IS
  'Category the reduction was filed under when posted, used by the Fee Concessions & Discounts report.';
DROP FUNCTION IF EXISTS public.create_fee_adjustment(uuid, text, numeric, text, date);
CREATE OR REPLACE FUNCTION public.create_fee_adjustment(
  p_student_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_reason text DEFAULT NULL::text,
  p_effective_date date DEFAULT NULL::date,
  p_category text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_id uuid;
  v_date date;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_adjustment_type NOT IN ('concession','discount','write_off','correction','scholarship') THEN
    RAISE EXCEPTION 'Invalid adjustment type';
  END IF;
  IF p_category IS NOT NULL AND btrim(p_category) <> ''
     AND p_category NOT IN ('sibling','orphan','scholarship','staff','concession','discount','write_off','other') THEN
    RAISE EXCEPTION 'Invalid concession category';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Enter an adjustment amount';
  END IF;
  IF abs(p_amount) > 10000000 THEN
    RAISE EXCEPTION 'That adjustment amount is too large';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'Student not found';
  END IF;
  v_date := COALESCE(p_effective_date, CURRENT_DATE);
  INSERT INTO public.school_fee_adjustments
    (student_id, adjustment_type, amount, reason, category, effective_date, entry_date, created_by)
  VALUES
    (p_student_id, p_adjustment_type, p_amount,
     nullif(btrim(coalesce(p_reason, '')), ''),
     nullif(btrim(coalesce(p_category, '')), ''),
     v_date, v_date, auth.uid())
  RETURNING id INTO v_id;
  PERFORM public.sync_fee_balance_from_challans(p_student_id);
  RETURN v_id;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_fee_adjustment(uuid, text, numeric, text, date, text) TO authenticated;
DROP FUNCTION IF EXISTS public.update_fee_adjustment(uuid, text, numeric, text, date);
CREATE OR REPLACE FUNCTION public.update_fee_adjustment(
  p_id uuid,
  p_adjustment_type text,
  p_amount numeric,
  p_reason text DEFAULT NULL::text,
  p_entry_date date DEFAULT NULL::date,
  p_category text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_old public.school_fee_adjustments;
  v_date date;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF p_adjustment_type NOT IN ('concession','discount','write_off','correction','scholarship') THEN
    RAISE EXCEPTION 'Invalid adjustment type';
  END IF;
  IF p_category IS NOT NULL AND btrim(p_category) <> ''
     AND p_category NOT IN ('sibling','orphan','scholarship','staff','concession','discount','write_off','other') THEN
    RAISE EXCEPTION 'Invalid concession category';
  END IF;
  IF p_amount IS NULL OR p_amount = 0 THEN
    RAISE EXCEPTION 'Enter an adjustment amount';
  END IF;
  IF abs(p_amount) > 10000000 THEN
    RAISE EXCEPTION 'That adjustment amount is too large';
  END IF;
  SELECT * INTO v_old FROM public.school_fee_adjustments WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Adjustment not found';
  END IF;
  v_date := COALESCE(p_entry_date, v_old.entry_date, CURRENT_DATE);
  INSERT INTO public.school_fee_adjustment_history
    (adjustment_id, student_id, action,
     previous_amount, new_amount,
     previous_reason, new_reason,
     new_category,
     previous_entry_date, new_entry_date,
     changed_by)
  VALUES
    (v_old.id, v_old.student_id, 'updated',
     v_old.amount, p_amount,
     v_old.reason, nullif(btrim(coalesce(p_reason, '')), ''),
     nullif(btrim(coalesce(p_category, '')), ''),
     v_old.entry_date, v_date,
     auth.uid());
  UPDATE public.school_fee_adjustments
  SET adjustment_type = p_adjustment_type,
      amount = p_amount,
      reason = nullif(btrim(coalesce(p_reason, '')), ''),
      remarks = nullif(btrim(coalesce(p_reason, '')), ''),
      category = nullif(btrim(coalesce(p_category, '')), ''),
      entry_date = v_date,
      effective_date = v_date,
      updated_at = now(),
      updated_by = auth.uid()
  WHERE id = p_id;
  PERFORM public.sync_fee_balance_from_challans(v_old.student_id);
  RETURN p_id;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.update_fee_adjustment(uuid, text, numeric, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_fee_adjustment(uuid, text, numeric, text, date, text) TO authenticated;


ALTER TABLE public.school_students
  ADD COLUMN IF NOT EXISTS concession_approval_status text,
  ADD COLUMN IF NOT EXISTS concession_approved_by text,
  ADD COLUMN IF NOT EXISTS concession_approved_at timestamptz;
DROP FUNCTION IF EXISTS public.set_concession_approval(uuid, text, text);
DROP FUNCTION IF EXISTS public.set_concession_approval(uuid, text, text, text);
CREATE OR REPLACE FUNCTION public.set_concession_approval(p_student_id uuid, p_status text, p_approver_name text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result_status text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject a concession.';
  END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Status must be approved or rejected.';
  END IF;
  IF p_student_id IS NULL THEN
    RAISE EXCEPTION 'A student must be selected.';
  END IF;
  UPDATE public.school_students
    SET concession_approval_status = p_status,
        concession_approved_by = NULLIF(BTRIM(COALESCE(p_approver_name, '')), ''),
        concession_approved_at = NOW()
    WHERE id = p_student_id
    RETURNING concession_approval_status INTO result_status;
  IF result_status IS NULL THEN
    RAISE EXCEPTION 'That student was not found.';
  END IF;
  RETURN result_status;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text) TO authenticated;


ALTER TABLE public.school_students
  ADD COLUMN IF NOT EXISTS concession_rejection_reason text;
DROP FUNCTION IF EXISTS public.set_concession_approval(uuid, text, text);
DROP FUNCTION IF EXISTS public.set_concession_approval(uuid, text, text, text);
CREATE OR REPLACE FUNCTION public.set_concession_approval(
  p_student_id uuid,
  p_status text,
  p_approver_name text,
  p_rejection_reason text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result_status text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject a concession.';
  END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Status must be approved or rejected.';
  END IF;
  IF p_student_id IS NULL THEN
    RAISE EXCEPTION 'A student must be selected.';
  END IF;
  UPDATE public.school_students
    SET concession_approval_status = p_status,
        concession_approved_by = NULLIF(BTRIM(COALESCE(p_approver_name, '')), ''),
        concession_approved_at = NOW(),
        concession_rejection_reason = CASE
          WHEN p_status = 'rejected' THEN NULLIF(BTRIM(COALESCE(p_rejection_reason, '')), '')
          ELSE NULL
        END
    WHERE id = p_student_id
    RETURNING concession_approval_status INTO result_status;
  IF result_status IS NULL THEN
    RAISE EXCEPTION 'That student was not found.';
  END IF;
  RETURN result_status;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text, text) TO authenticated;


UPDATE school_students
SET concession_approval_status = 'pending'
WHERE fee_concession_category IN ('orphan', 'scholarship', 'staff')
  AND concession_approval_status IS NULL;


CREATE OR REPLACE FUNCTION public.set_concession_approval(
  p_student_id uuid,
  p_status text,
  p_approver_name text,
  p_rejection_reason text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  result_status text;
  v_student public.school_students%ROWTYPE;
  v_category_label text;
  v_title text;
  v_body text;
  v_approver text;
  v_reason text;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject a concession.';
  END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Status must be approved or rejected.';
  END IF;
  IF p_student_id IS NULL THEN
    RAISE EXCEPTION 'A student must be selected.';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student was not found.';
  END IF;
  v_approver := NULLIF(BTRIM(COALESCE(p_approver_name, '')), '');
  v_reason := NULLIF(BTRIM(COALESCE(p_rejection_reason, '')), '');
  -- Map the stored category key to a readable label for the notification body.
  v_category_label := CASE v_student.fee_concession_category
    WHEN 'orphan' THEN 'orphan concession'
    WHEN 'scholarship' THEN 'scholarship'
    WHEN 'staff' THEN 'staff-child concession'
    ELSE COALESCE(v_student.fee_concession_category, 'concession')
  END;
  UPDATE public.school_students
  SET concession_approval_status = p_status,
      concession_approved_by = v_approver,
      concession_approved_at = NOW(),
      concession_rejection_reason = CASE
        WHEN p_status = 'rejected' THEN v_reason
        ELSE NULL
      END
  WHERE id = p_student_id
  RETURNING concession_approval_status INTO result_status;
  IF result_status IS NULL THEN
    RAISE EXCEPTION 'That student was not found.';
  END IF;
  -- Build the portal notification so the parent and student see the decision.
  IF p_status = 'approved' THEN
    v_title := 'Concession approved — ' || v_student.full_name;
    v_body := format(
      'The %s for %s (%s · Section %s) has been approved%s. The concession will now be applied to the monthly fee.',
      v_category_label,
      v_student.full_name,
      v_student.class_name,
      v_student.section_name,
      CASE WHEN v_approver IS NOT NULL THEN ' by ' || v_approver ELSE '' END
    );
  ELSE
    v_title := 'Concession rejected — ' || v_student.full_name;
    v_body := format(
      'The %s for %s (%s · Section %s) has been rejected%s. The concession will not be applied to the monthly fee.',
      v_category_label,
      v_student.full_name,
      v_student.class_name,
      v_student.section_name,
      CASE WHEN v_approver IS NOT NULL THEN ' by ' || v_approver ELSE '' END
    );
    IF v_reason IS NOT NULL THEN
      v_body := v_body || chr(10) || 'Reason: ' || v_reason;
    END IF;
  END IF;
  INSERT INTO public.school_portal_notifications (
    student_id, notification_type, title, body, attendance_date, created_by
  )
  VALUES (
    p_student_id, 'concession_approval', v_title, v_body, CURRENT_DATE, auth.uid()
  )
  ON CONFLICT (student_id, notification_type, attendance_date)
  DO UPDATE SET
    title = EXCLUDED.title,
    body = EXCLUDED.body,
    created_by = EXCLUDED.created_by,
    created_at = now();
  RETURN result_status;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_concession_approval(uuid, text, text, text) TO authenticated;