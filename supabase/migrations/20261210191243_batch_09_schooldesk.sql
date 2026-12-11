ALTER TABLE public.school_notice_templates
  ADD COLUMN IF NOT EXISTS title text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'NOTICE',
  ADD COLUMN IF NOT EXISTS body_english text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS body_urdu text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS is_active boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS created_at timestamp with time zone NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS created_by uuid,
  ADD COLUMN IF NOT EXISTS updated_by uuid;
ALTER TABLE public.school_notice_templates
  DROP CONSTRAINT IF EXISTS school_notice_templates_notice_type_check;
ALTER TABLE public.school_notice_templates
  DROP CONSTRAINT IF EXISTS school_notice_templates_category_check;
ALTER TABLE public.school_notice_templates
  ADD CONSTRAINT school_notice_templates_category_check
  CHECK (category IN ('NOTICE', 'REMINDER', 'WARNING', 'ATTENDANCE', 'FEE', 'HOMEWORK', 'EXAM', 'GENERAL'));
ALTER TABLE public.school_notice_templates
  ADD CONSTRAINT school_notice_templates_notice_type_check
  CHECK (notice_type ~ '^[a-z][a-z0-9_]{0,40}$');
UPDATE public.school_notice_templates
SET title = initcap(replace(notice_type, '_', ' '))
WHERE title = '';
UPDATE public.school_notice_templates
SET category = CASE notice_type
  WHEN 'fee_clearance_reminder' THEN 'REMINDER'
  WHEN 'warning_notice' THEN 'WARNING'
  WHEN 'absentee_alert' THEN 'ATTENDANCE'
  WHEN 'leave_alert' THEN 'ATTENDANCE'
  WHEN 'late_alert' THEN 'ATTENDANCE'
  WHEN 'homework_alert' THEN 'HOMEWORK'
  WHEN 'homework_reminder' THEN 'HOMEWORK'
  ELSE 'NOTICE'
END
WHERE category = 'NOTICE' AND notice_type <> 'notice';
UPDATE public.school_notice_templates
SET body_english = template_text
WHERE language = 'English' AND body_english = '' AND template_text <> '';
UPDATE public.school_notice_templates
SET body_urdu = template_text
WHERE language = 'Urdu' AND body_urdu = '' AND template_text <> '';
INSERT INTO public.school_notice_templates
  (notice_type, language, template_text, title, category, body_english, body_urdu)
VALUES
  ('fee_due_reminder', 'English',
   'Dear Parent or Guardian, this is a reminder that Rs {{due_amount}} of school fee for {{student_name}} ({{class_name}}, Roll No {{roll_no}}) is still payable. Kindly clear it at the school office at your earliest convenience.',
   'Fee due reminder', 'FEE',
   'Dear Parent or Guardian, this is a reminder that Rs {{due_amount}} of school fee for {{student_name}} ({{class_name}}, Roll No {{roll_no}}) is still payable. Kindly clear it at the school office at your earliest convenience.',
   'محترم والدین، اطلاع دیا جاتا ہے کہ {{student_name}} (کلاس {{class_name}}، رول نمبر {{roll_no}}) کی فیس میں سے {{due_amount}} روپے ابھی تک واجب الادا ہیں۔ براہ کرم سہولت کے مطابق اسکول دفتر میں ادائیگی کر دیں۔'),
  ('attendance_warning', 'English',
   'Dear Parent or Guardian, the attendance of {{student_name}} ({{class_name}}, Roll No {{roll_no}}) has been irregular. We request your cooperation in sending the child to school regularly so that studies are not affected.',
   'Irregular attendance warning', 'ATTENDANCE',
   'Dear Parent or Guardian, the attendance of {{student_name}} ({{class_name}}, Roll No {{roll_no}}) has been irregular. We request your cooperation in sending the child to school regularly so that studies are not affected.',
   'محترم والدین، {{student_name}} (کلاس {{class_name}}، رول نمبر {{roll_no}}) کی حاضری باقاعدہ نہیں رہی۔ براہ کرم بچے کو روزانہ اسکول بھیجنے میں تعاون فرمائیں تاکہ تعلیم متاثر نہ ہو۔'),
  ('exam_result_notice', 'English',
   'Dear Parent or Guardian, the result of {{student_name}} ({{class_name}}, Roll No {{roll_no}}) has been prepared. Kindly collect the report card from the school office on {{date}}.',
   'Result collection notice', 'EXAM',
   'Dear Parent or Guardian, the result of {{student_name}} ({{class_name}}, Roll No {{roll_no}}) has been prepared. Kindly collect the report card from the school office on {{date}}.',
   'محترم والدین، {{student_name}} (کلاس {{class_name}}، رول نمبر {{roll_no}}) کا نتیجہ تیار ہے۔ براہ کرم {{date}} کو اسکول دفتر سے رپورٹ کارڈ وصول کریں۔'),
  ('general_notice', 'English',
   'Dear Parent or Guardian, this is to inform you about {{student_name}} ({{class_name}}). Please contact the school office if you need any further detail.',
   'General notice', 'NOTICE',
   'Dear Parent or Guardian, this is to inform you about {{student_name}} ({{class_name}}). Please contact the school office if you need any further detail.',
   'محترم والدین، یہ اطلاع {{student_name}} (کلاس {{class_name}}) کے بارے میں ہے۔ مزید تفصیل کے لیے اسکول دفتر سے رابطہ فرمائیں۔')
ON CONFLICT (notice_type, language) DO NOTHING;
CREATE TABLE IF NOT EXISTS public.school_sent_notices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid REFERENCES public.school_students(id) ON DELETE CASCADE,
  template_id uuid,
  title text NOT NULL DEFAULT '',
  category text NOT NULL DEFAULT 'NOTICE',
  body_english text NOT NULL DEFAULT '',
  body_urdu text NOT NULL DEFAULT '',
  language text NOT NULL DEFAULT 'English',
  rendered_text text NOT NULL DEFAULT '',
  delivery_channels text[] NOT NULL DEFAULT '{}',
  status text NOT NULL DEFAULT 'logged',
  whatsapp_number text NOT NULL DEFAULT '',
  portal_notification_id uuid,
  sent_by uuid DEFAULT auth.uid(),
  sent_by_name text NOT NULL DEFAULT '',
  created_at timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE public.school_sent_notices
  DROP CONSTRAINT IF EXISTS school_sent_notices_language_check;
ALTER TABLE public.school_sent_notices
  ADD CONSTRAINT school_sent_notices_language_check
  CHECK (language IN ('English', 'Urdu', 'Bilingual'));
ALTER TABLE public.school_sent_notices
  DROP CONSTRAINT IF EXISTS school_sent_notices_status_check;
ALTER TABLE public.school_sent_notices
  ADD CONSTRAINT school_sent_notices_status_check
  CHECK (status IN ('logged', 'sent', 'portal_only', 'failed'));
CREATE INDEX IF NOT EXISTS school_sent_notices_student_idx
  ON public.school_sent_notices (student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS school_sent_notices_created_idx
  ON public.school_sent_notices (created_at DESC);
ALTER TABLE public.school_sent_notices ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_sent_notices TO authenticated;
DROP POLICY IF EXISTS "Staff can read sent notices" ON public.school_sent_notices;
CREATE POLICY "Staff can read sent notices"
ON public.school_sent_notices FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Parents and students can read their sent notices" ON public.school_sent_notices;
CREATE POLICY "Parents and students can read their sent notices"
ON public.school_sent_notices FOR SELECT
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_sent_notices.student_id
  )
  OR student_id = own_student_id()
);
DROP POLICY IF EXISTS "Staff can add sent notices" ON public.school_sent_notices;
CREATE POLICY "Staff can add sent notices"
ON public.school_sent_notices FOR INSERT
TO authenticated
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "Staff can change sent notices" ON public.school_sent_notices;
CREATE POLICY "Staff can change sent notices"
ON public.school_sent_notices FOR UPDATE
TO authenticated
USING (is_staff())
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "Staff can remove sent notices" ON public.school_sent_notices;
CREATE POLICY "Staff can remove sent notices"
ON public.school_sent_notices FOR DELETE
TO authenticated
USING (is_staff());
REVOKE ALL ON public.school_notice_templates FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_notice_templates TO authenticated;
DROP POLICY IF EXISTS "School workspace can read notice templates" ON public.school_notice_templates;
CREATE POLICY "School workspace can read notice templates"
ON public.school_notice_templates FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "School workspace can add notice templates" ON public.school_notice_templates;
CREATE POLICY "School workspace can add notice templates"
ON public.school_notice_templates FOR INSERT
TO authenticated
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "School workspace can update notice templates" ON public.school_notice_templates;
CREATE POLICY "School workspace can update notice templates"
ON public.school_notice_templates FOR UPDATE
TO authenticated
USING (is_staff())
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "School workspace can remove notice templates" ON public.school_notice_templates;
CREATE POLICY "School workspace can remove notice templates"
ON public.school_notice_templates FOR DELETE
TO authenticated
USING (is_staff());
CREATE OR REPLACE FUNCTION public.save_notice_template(
  p_id uuid,
  p_title text,
  p_category text,
  p_notice_type text,
  p_body_english text,
  p_body_urdu text,
  p_is_active boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_title text := btrim(coalesce(p_title, ''));
  v_category text := upper(btrim(coalesce(p_category, 'NOTICE')));
  v_type text := lower(btrim(coalesce(p_notice_type, '')));
  v_english text := coalesce(p_body_english, '');
  v_urdu text := coalesce(p_body_urdu, '');
  v_legacy text;
  v_id uuid;
BEGIN
  IF NOT is_staff() THEN
    RAISE EXCEPTION 'Only school staff can manage message templates.';
  END IF;
  IF v_title = '' THEN
    RAISE EXCEPTION 'Give the template a title.';
  END IF;
  IF v_category NOT IN ('NOTICE', 'REMINDER', 'WARNING', 'ATTENDANCE', 'FEE', 'HOMEWORK', 'EXAM', 'GENERAL') THEN
    RAISE EXCEPTION 'Choose a valid category.';
  END IF;
  -- The kind is what other parts of the app look the wording up by, so it is derived
  -- from the title when the office has not set one, and always kept in a safe shape.
  IF v_type = '' THEN
    v_type := regexp_replace(lower(v_title), '[^a-z0-9]+', '_', 'g');
    v_type := btrim(v_type, '_');
    v_type := left(v_type, 40);
  END IF;
  IF v_type !~ '^[a-z][a-z0-9_]{0,40}$' THEN
    v_type := 'notice_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  END IF;
  IF btrim(v_english) = '' AND btrim(v_urdu) = '' THEN
    RAISE EXCEPTION 'Write the message in English, Urdu, or both.';
  END IF;
  -- The absentee, homework and assistant features read the older single column, so it
  -- follows the English wording and falls back to Urdu when only Urdu was written.
  v_legacy := CASE WHEN btrim(v_english) <> '' THEN v_english ELSE v_urdu END;
  IF p_id IS NULL THEN
    -- A brand-new template needs both language rows to satisfy the unique key.
    INSERT INTO public.school_notice_templates
      (notice_type, language, template_text, title, category, body_english, body_urdu,
       is_active, created_at, created_by, updated_by)
    VALUES
      (v_type, 'English', v_legacy, v_title, v_category, v_english, v_urdu,
       coalesce(p_is_active, true), now(), auth.uid(), auth.uid())
    ON CONFLICT (notice_type, language) DO UPDATE
      SET title = EXCLUDED.title,
          category = EXCLUDED.category,
          body_english = EXCLUDED.body_english,
          body_urdu = EXCLUDED.body_urdu,
          is_active = EXCLUDED.is_active,
          template_text = EXCLUDED.template_text,
          updated_at = now(),
          updated_by = auth.uid()
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.school_notice_templates
    SET title = v_title,
        category = v_category,
        notice_type = v_type,
        body_english = v_english,
        body_urdu = v_urdu,
        is_active = coalesce(p_is_active, true),
        template_text = v_legacy,
        updated_at = now(),
        updated_by = auth.uid()
    WHERE id = p_id
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'That template no longer exists.';
    END IF;
  END IF;
  RETURN v_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.delete_notice_template(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT is_staff() THEN
    RAISE EXCEPTION 'Only school staff can manage message templates.';
  END IF;
  DELETE FROM public.school_notice_templates WHERE id = p_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.send_student_notice(
  p_student_id uuid,
  p_template_id uuid,
  p_title text,
  p_category text,
  p_body_english text,
  p_body_urdu text,
  p_language text,
  p_rendered_text text,
  p_channels text[],
  p_whatsapp_number text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_language text := coalesce(nullif(btrim(p_language), ''), 'English');
  v_channels text[] := coalesce(p_channels, ARRAY[]::text[]);
  v_post_to_portal boolean := 'portal' = ANY (v_channels);
  v_notification_id uuid;
  v_notice_id uuid;
  v_sender text;
  v_student_name text;
BEGIN
  IF NOT is_staff() THEN
    RAISE EXCEPTION 'Only school staff can send a notice.';
  END IF;
  IF p_student_id IS NULL THEN
    RAISE EXCEPTION 'Choose a student before sending a notice.';
  END IF;
  IF btrim(coalesce(p_rendered_text, '')) = '' THEN
    RAISE EXCEPTION 'The notice is empty.';
  END IF;
  IF v_language NOT IN ('English', 'Urdu', 'Bilingual') THEN
    RAISE EXCEPTION 'Choose English, Urdu or both.';
  END IF;
  SELECT coalesce(nullif(btrim(full_name), ''), 'School office')
    INTO v_sender
  FROM public.user_profiles
  WHERE id = auth.uid();
  SELECT full_name INTO v_student_name
  FROM public.school_students
  WHERE id = p_student_id;
  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'That student could not be found.';
  END IF;
  -- The portal inbox only carries the wording; the history keeps the full record.
  IF v_post_to_portal THEN
    INSERT INTO public.school_portal_notifications
      (student_id, notification_type, title, body, audience, created_by)
    VALUES
      (p_student_id, 'student_notice', coalesce(nullif(btrim(p_title), ''), 'Notice from the school'),
       p_rendered_text, 'parent', auth.uid())
    RETURNING id INTO v_notification_id;
  END IF;
  INSERT INTO public.school_sent_notices
    (student_id, template_id, title, category, body_english, body_urdu, language,
     rendered_text, delivery_channels, status, whatsapp_number,
     portal_notification_id, sent_by, sent_by_name)
  VALUES
    (p_student_id, p_template_id, coalesce(nullif(btrim(p_title), ''), 'Notice'),
     coalesce(nullif(upper(btrim(p_category)), ''), 'NOTICE'),
     coalesce(p_body_english, ''), coalesce(p_body_urdu, ''), v_language,
     p_rendered_text, v_channels,
     CASE WHEN v_post_to_portal THEN 'portal_only' ELSE 'logged' END,
     coalesce(p_whatsapp_number, ''), v_notification_id, auth.uid(), coalesce(v_sender, ''))
  RETURNING id INTO v_notice_id;
  RETURN v_notice_id;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.save_notice_template(uuid, text, text, text, text, text, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_notice_template(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.send_student_notice(uuid, uuid, text, text, text, text, text, text, text[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_notice_template(uuid, text, text, text, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_notice_template(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.send_student_notice(uuid, uuid, text, text, text, text, text, text, text[], text) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_live_class_hands (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_id uuid NOT NULL REFERENCES public.school_live_classes(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  raised_at timestamptz NOT NULL DEFAULT now(),
  lowered_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS school_live_class_hands_key
  ON public.school_live_class_hands (class_id, student_id);
CREATE INDEX IF NOT EXISTS school_live_class_hands_class_idx
  ON public.school_live_class_hands (class_id, raised_at DESC);
ALTER TABLE public.school_live_class_hands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_live_class_hands FROM anon;
GRANT SELECT ON public.school_live_class_hands TO authenticated;
DROP POLICY IF EXISTS "Staff and families can read live class hands" ON public.school_live_class_hands;
CREATE POLICY "Staff and families can read live class hands"
ON public.school_live_class_hands FOR SELECT
TO authenticated
USING (
  public.is_staff()
  OR student_id = public.own_student_id()
  OR EXISTS (
    SELECT 1 FROM public.parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_live_class_hands.student_id
  )
);
CREATE OR REPLACE FUNCTION public.raise_hand(
  p_class_id uuid,
  p_student_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_class public.school_live_classes;
  v_student public.school_students;
  v_row public.school_live_class_hands;
BEGIN
  SELECT * INTO v_class FROM public.school_live_classes WHERE id = p_class_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That live class no longer exists.';
  END IF;
  IF v_class.status NOT IN ('approved', 'live') THEN
    RAISE EXCEPTION 'This live class is not open yet.';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That student record no longer exists.';
  END IF;
  IF v_student.status <> 'active' THEN
    RAISE EXCEPTION 'This student is not an active learner.';
  END IF;
  IF lower(btrim(v_student.class_name)) <> lower(btrim(v_class.class_name))
     OR lower(btrim(v_student.section_name)) <> lower(btrim(v_class.section_name)) THEN
    RAISE EXCEPTION 'This live class is not for %''s class.', v_student.full_name;
  END IF;
  IF NOT (
    public.is_staff()
    OR v_student.id = public.own_student_id()
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid() AND psl.student_id = v_student.id
    )
  ) THEN
    RAISE EXCEPTION 'You cannot raise a hand for this student.';
  END IF;
  INSERT INTO public.school_live_class_hands
    (class_id, student_id, student_name, raised_at, lowered_at)
  VALUES
    (p_class_id, p_student_id, v_student.full_name, now(), NULL)
  ON CONFLICT (class_id, student_id) DO UPDATE
    SET raised_at = now(),
        lowered_at = NULL,
        updated_at = now()
  RETURNING * INTO v_row;
  RETURN jsonb_build_object(
    'ok', true,
    'student_id', v_row.student_id,
    'student_name', v_row.student_name,
    'raised_at', v_row.raised_at
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.lower_hand(
  p_class_id uuid,
  p_student_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_row public.school_live_class_hands;
BEGIN
  SELECT * INTO v_row
  FROM public.school_live_class_hands
  WHERE class_id = p_class_id AND student_id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This student has not raised a hand.';
  END IF;
  IF NOT (
    public.is_staff()
    OR v_row.student_id = public.own_student_id()
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid() AND psl.student_id = v_row.student_id
    )
  ) THEN
    RAISE EXCEPTION 'You cannot lower a hand for this student.';
  END IF;
  UPDATE public.school_live_class_hands
     SET lowered_at = now(),
         updated_at = now()
   WHERE id = v_row.id
  RETURNING * INTO v_row;
  RETURN jsonb_build_object(
    'ok', true,
    'student_id', v_row.student_id,
    'student_name', v_row.student_name,
    'lowered_at', v_row.lowered_at
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.raise_hand(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.lower_hand(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.raise_hand(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lower_hand(uuid, uuid) TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_gallery_media (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  target_type text NOT NULL DEFAULT 'student',
  student_id uuid REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text,
  class_name text NOT NULL,
  section_name text NOT NULL,
  title text NOT NULL,
  caption text,
  media_type text NOT NULL,
  media_url text NOT NULL,
  uploader_id uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  uploader_name text NOT NULL,
  uploader_role text NOT NULL,
  status text NOT NULL DEFAULT 'pending',
  approved_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  approved_at timestamptz,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_gallery_media_target_type_check CHECK (target_type IN ('student', 'class')),
  CONSTRAINT school_gallery_media_media_type_check CHECK (media_type IN ('image', 'video')),
  CONSTRAINT school_gallery_media_status_check CHECK (status IN ('pending', 'approved', 'rejected')),
  CONSTRAINT school_gallery_media_role_check CHECK (uploader_role IN ('admin', 'teacher', 'accountant', 'office_assistant')),
  CONSTRAINT school_gallery_media_target_check CHECK (
    (target_type = 'student' AND student_id IS NOT NULL)
    OR (target_type = 'class' AND student_id IS NULL)
  ),
  CONSTRAINT school_gallery_media_title_check CHECK (length(btrim(title)) BETWEEN 1 AND 120),
  CONSTRAINT school_gallery_media_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_gallery_media_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_gallery_media_media_url_check CHECK (length(media_url) BETWEEN 20 AND 12000000)
);
CREATE INDEX IF NOT EXISTS school_gallery_media_status_idx
  ON public.school_gallery_media (status, created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_student_idx
  ON public.school_gallery_media (student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_class_idx
  ON public.school_gallery_media (lower(btrim(class_name)), lower(btrim(section_name)), created_at DESC);
CREATE INDEX IF NOT EXISTS school_gallery_media_uploader_idx
  ON public.school_gallery_media (uploader_id, created_at DESC);
CREATE OR REPLACE FUNCTION public.touch_gallery_media()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF length(btrim(coalesce(NEW.title, ''))) = 0
     OR length(btrim(coalesce(NEW.media_url, ''))) = 0
     OR length(btrim(coalesce(NEW.class_name, ''))) = 0
     OR length(btrim(coalesce(NEW.section_name, ''))) = 0 THEN
    RAISE EXCEPTION 'A gallery item needs a title, a class and a photo or video.';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.touch_gallery_media() FROM PUBLIC, anon;
DROP TRIGGER IF EXISTS school_gallery_media_touch ON public.school_gallery_media;
CREATE TRIGGER school_gallery_media_touch
BEFORE INSERT OR UPDATE ON public.school_gallery_media
FOR EACH ROW EXECUTE FUNCTION public.touch_gallery_media();
CREATE OR REPLACE FUNCTION public.review_gallery_media(
  p_media_id uuid,
  p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_media public.school_gallery_media;
  v_decision text := lower(btrim(coalesce(p_decision, '')));
  v_title text;
  v_body text;
  v_notices integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject gallery media.';
  END IF;
  IF v_decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'A review decision must be approved or rejected.';
  END IF;
  SELECT * INTO v_media
  FROM public.school_gallery_media
  WHERE id = p_media_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That gallery item no longer exists.';
  END IF;
  UPDATE public.school_gallery_media
     SET status = v_decision,
         approved_by = CASE WHEN v_decision = 'approved' THEN auth.uid() ELSE NULL END,
         approved_at = CASE WHEN v_decision = 'approved' THEN now() ELSE NULL END,
         reviewed_at = now(),
         updated_at = now()
   WHERE id = p_media_id;
  IF v_decision = 'approved' AND v_media.status <> 'approved' THEN
    v_title := CASE WHEN v_media.media_type = 'video' THEN 'New video from school' ELSE 'New photo from school' END;
    v_body := format(
      '%s shared "%s" for %s %s.%s',
      v_media.uploader_name,
      v_media.title,
      v_media.class_name,
      v_media.section_name,
      CASE WHEN v_media.caption IS NULL OR btrim(v_media.caption) = '' THEN '' ELSE ' ' || v_media.caption END
    );
    IF v_media.target_type = 'student' THEN
      INSERT INTO public.school_portal_notifications
        (student_id, notification_type, title, body, attendance_date, created_by)
      VALUES
        (v_media.student_id, 'gallery_media', v_title, v_body, NULL, auth.uid());
      GET DIAGNOSTICS v_notices = ROW_COUNT;
    ELSE
      INSERT INTO public.school_portal_notifications
        (student_id, notification_type, title, body, attendance_date, created_by)
      SELECT s.id, 'gallery_media', v_title, v_body, NULL, auth.uid()
      FROM public.school_students s
      WHERE s.status = 'active'
        AND lower(btrim(s.class_name)) = lower(btrim(v_media.class_name))
        AND lower(btrim(s.section_name)) = lower(btrim(v_media.section_name));
      GET DIAGNOSTICS v_notices = ROW_COUNT;
    END IF;
  END IF;
  RETURN jsonb_build_object('status', v_decision, 'parent_notices', v_notices);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.review_gallery_media(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_gallery_media(uuid, text) TO authenticated;
ALTER TABLE public.school_gallery_media ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_gallery_media FROM anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.school_gallery_media TO authenticated;
GRANT UPDATE (status, approved_by, approved_at, reviewed_at) ON public.school_gallery_media TO authenticated;
DROP POLICY IF EXISTS "Staff can read gallery media" ON public.school_gallery_media;
CREATE POLICY "Staff can read gallery media"
ON public.school_gallery_media FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Families can read approved gallery media" ON public.school_gallery_media;
CREATE POLICY "Families can read approved gallery media"
ON public.school_gallery_media FOR SELECT
TO authenticated
USING (
  status = 'approved'
  AND (
    (
      target_type = 'student'
      AND (
        student_id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid()
            AND psl.student_id = school_gallery_media.student_id
        )
      )
    )
    OR (
      target_type = 'class'
      AND EXISTS (
        SELECT 1 FROM public.school_students s
        WHERE s.status = 'active'
          AND lower(btrim(s.class_name)) = lower(btrim(school_gallery_media.class_name))
          AND lower(btrim(s.section_name)) = lower(btrim(school_gallery_media.section_name))
          AND (
            s.id = public.own_student_id()
            OR EXISTS (
              SELECT 1 FROM public.parent_student_links psl
              WHERE psl.parent_user_id = auth.uid()
                AND psl.student_id = s.id
            )
          )
      )
    )
  )
);
DROP POLICY IF EXISTS "Staff can share gallery media" ON public.school_gallery_media;
CREATE POLICY "Staff can share gallery media"
ON public.school_gallery_media FOR INSERT
TO authenticated
WITH CHECK (
  public.is_staff()
  AND status = 'pending'
  AND approved_at IS NULL
  AND approved_by IS NULL
  AND reviewed_at IS NULL
);
DROP POLICY IF EXISTS "Admins can review gallery media" ON public.school_gallery_media;
CREATE POLICY "Admins can review gallery media"
ON public.school_gallery_media FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS "Admins and uploaders can remove gallery media" ON public.school_gallery_media;
CREATE POLICY "Admins and uploaders can remove gallery media"
ON public.school_gallery_media FOR DELETE
TO authenticated
USING (public.is_admin() OR (uploader_id = auth.uid() AND status = 'pending'));


CREATE TABLE IF NOT EXISTS public.school_fee_followups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  section_name text NOT NULL DEFAULT '',
  due_amount numeric NOT NULL DEFAULT 0,
  outcome text NOT NULL,
  promised_date date,
  remarks text NOT NULL DEFAULT '',
  voice_url text,
  voice_name text,
  voice_seconds integer,
  screenshot_url text,
  screenshot_name text,
  logged_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  logged_by_name text NOT NULL DEFAULT '',
  logged_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_followups_outcome_check
    CHECK (outcome IN ('promised', 'whatsapp', 'no_answer', 'switched_off', 'dispute')),
  CONSTRAINT school_fee_followups_promise_check
    CHECK (outcome <> 'promised' OR promised_date IS NOT NULL),
  CONSTRAINT school_fee_followups_remarks_check
    CHECK (char_length(btrim(remarks)) BETWEEN 2 AND 2000),
  CONSTRAINT school_fee_followups_due_check
    CHECK (due_amount >= 0),
  CONSTRAINT school_fee_followups_voice_check
    CHECK (voice_url IS NULL OR char_length(voice_url) BETWEEN 10 AND 12000000),
  CONSTRAINT school_fee_followups_shot_check
    CHECK (screenshot_url IS NULL OR char_length(screenshot_url) BETWEEN 10 AND 12000000)
);
CREATE INDEX IF NOT EXISTS school_fee_followups_student_idx
  ON public.school_fee_followups (student_id, logged_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_followups_logged_idx
  ON public.school_fee_followups (logged_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_followups_promise_idx
  ON public.school_fee_followups (promised_date)
  WHERE outcome = 'promised';
CREATE OR REPLACE FUNCTION public.lock_fee_followup_log()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student_name text;
  v_class text;
  v_section text;
  v_due numeric;
  v_staff_name text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Only signed-in school staff can log a fee follow-up.';
  END IF;
  IF NEW.student_id IS NULL THEN
    RAISE EXCEPTION 'A follow-up must be logged against a student.';
  END IF;
  SELECT s.full_name, s.class_name, s.section_name, coalesce(s.fee_balance, 0)
    INTO v_student_name, v_class, v_section, v_due
    FROM public.school_students s
   WHERE s.id = NEW.student_id;
  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'That student record no longer exists.';
  END IF;
  SELECT u.full_name INTO v_staff_name
    FROM public.user_profiles u
   WHERE u.id = auth.uid();
  NEW.outcome := lower(btrim(coalesce(NEW.outcome, '')));
  NEW.remarks := btrim(coalesce(NEW.remarks, ''));
  NEW.student_name := v_student_name;
  NEW.class_name := coalesce(v_class, '');
  NEW.section_name := coalesce(v_section, '');
  NEW.due_amount := v_due;
  NEW.logged_by := auth.uid();
  NEW.logged_by_name := coalesce(v_staff_name, 'School staff');
  NEW.logged_at := now();
  NEW.created_at := now();
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS school_fee_followups_lock ON public.school_fee_followups;
CREATE TRIGGER school_fee_followups_lock
BEFORE INSERT ON public.school_fee_followups
FOR EACH ROW EXECUTE FUNCTION public.lock_fee_followup_log();
REVOKE EXECUTE ON FUNCTION public.lock_fee_followup_log() FROM PUBLIC, anon, authenticated;
ALTER TABLE public.school_fee_followups ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Staff can read fee follow-ups" ON public.school_fee_followups;
CREATE POLICY "Staff can read fee follow-ups"
ON public.school_fee_followups FOR SELECT
TO authenticated
USING (public.is_staff());
DROP POLICY IF EXISTS "Staff can log fee follow-ups" ON public.school_fee_followups;
CREATE POLICY "Staff can log fee follow-ups"
ON public.school_fee_followups FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());
DROP POLICY IF EXISTS "Admins can remove a fee follow-up" ON public.school_fee_followups;
CREATE POLICY "Admins can remove a fee follow-up"
ON public.school_fee_followups FOR DELETE
TO authenticated
USING (public.is_admin());
GRANT SELECT ON public.school_fee_followups TO authenticated;
GRANT DELETE ON public.school_fee_followups TO authenticated;
GRANT INSERT (
  student_id, outcome, promised_date, remarks,
  voice_url, voice_name, voice_seconds, screenshot_url, screenshot_name
) ON public.school_fee_followups TO authenticated;
DROP VIEW IF EXISTS public.school_fee_followup_latest;
CREATE VIEW public.school_fee_followup_latest
WITH (security_invoker = true) AS
SELECT DISTINCT ON (student_id)
  id, student_id, student_name, class_name, section_name, due_amount,
  outcome, promised_date, remarks, voice_url, screenshot_url,
  logged_by, logged_by_name, logged_at
FROM public.school_fee_followups
ORDER BY student_id, logged_at DESC;
GRANT SELECT ON public.school_fee_followup_latest TO authenticated;


REVOKE ALL ON public.school_fee_followups FROM anon, authenticated;
GRANT SELECT, DELETE ON public.school_fee_followups TO authenticated;
GRANT INSERT (
  student_id, outcome, promised_date, remarks,
  voice_url, voice_name, voice_seconds, screenshot_url, screenshot_name
) ON public.school_fee_followups TO authenticated;
REVOKE ALL ON public.school_fee_followup_latest FROM anon, authenticated;
GRANT SELECT ON public.school_fee_followup_latest TO authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_sections' AND column_name = 'sort_order'
  ) THEN
    ALTER TABLE public.school_sections ADD COLUMN sort_order integer NOT NULL DEFAULT 0;
  END IF;
END $$;
INSERT INTO public.school_sections (class_name, section_name, sort_order)
SELECT c.class_name, s.section_name, s.sort_order
FROM public.school_class_names c
CROSS JOIN public.school_section_names s
ON CONFLICT (class_name, section_name) DO NOTHING;
INSERT INTO public.school_sections (class_name, section_name, sort_order)
SELECT btrim(used.class_name), btrim(used.section_name),
       1000 + row_number() OVER (ORDER BY btrim(used.class_name), btrim(used.section_name))
FROM (
  SELECT class_name, section_name FROM public.school_students
  UNION
  SELECT class_name, section_name FROM public.school_timetables
  UNION
  SELECT class_name, section_name FROM public.school_fee_challans
) AS used
WHERE nullif(btrim(coalesce(used.class_name, '')), '') IS NOT NULL
  AND nullif(btrim(coalesce(used.section_name, '')), '') IS NOT NULL
ON CONFLICT (class_name, section_name) DO NOTHING;
CREATE OR REPLACE FUNCTION public.class_section_usage(p_class text)
RETURNS TABLE (section_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT s.section_name,
         (SELECT count(*) FROM public.school_students x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name)),
         (SELECT count(*) FROM public.school_timetables x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
       + (SELECT count(*) FROM public.school_homework x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
       + (SELECT count(*) FROM public.school_fee_challans x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
  FROM public.school_sections s
  WHERE btrim(coalesce(s.class_name, '')) = btrim(coalesce(p_class, ''))
  ORDER BY s.sort_order, s.section_name;
$$;
REVOKE ALL ON FUNCTION public.class_section_usage(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.class_section_usage(text) TO authenticated;
CREATE OR REPLACE FUNCTION public.add_class_section(p_class text, p_name text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_next integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can add sections';
  END IF;
  IF v_class = '' OR v_name = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_class) THEN
    RAISE EXCEPTION 'That class is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name) THEN
    RAISE EXCEPTION 'This class already has a section with that name';
  END IF;
  SELECT coalesce(max(sort_order), 0) + 1 INTO v_next
  FROM public.school_sections WHERE btrim(class_name) = v_class;
  INSERT INTO public.school_sections (class_name, section_name, sort_order)
  VALUES (v_class, v_name, v_next);
  RETURN jsonb_build_object('section_name', v_name, 'sort_order', v_next);
END;
$$;
REVOKE ALL ON FUNCTION public.add_class_section(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_class_section(text, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.rename_class_section(p_class text, p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename sections';
  END IF;
  IF v_class = '' OR v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('section_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_from) THEN
    RAISE EXCEPTION 'That section is not in this class';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_to) THEN
    RAISE EXCEPTION 'This class already has a section with that name';
  END IF;
  UPDATE public.school_students SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;
  UPDATE public.school_sections SET section_name = v_to
   WHERE btrim(class_name) = v_class AND btrim(section_name) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_timetables SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_homework_alerts SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_absentee_queue SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_sms_log SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_challans SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_staff_subject_assignments SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_gallery_media SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_live_classes SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  UPDATE public.school_fee_followups SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;
  RETURN jsonb_build_object('section_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;
REVOKE ALL ON FUNCTION public.rename_class_section(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_class_section(text, text, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.remove_class_section(p_class text, p_name text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_students integer := 0;
  v_others integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can remove sections';
  END IF;
  IF v_class = '' OR v_name = '' THEN
    RAISE EXCEPTION 'Choose the section to remove';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name) THEN
    RAISE EXCEPTION 'That section is not in this class';
  END IF;
  SELECT count(*) INTO v_students FROM public.school_students
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_name;
  SELECT (SELECT count(*) FROM public.school_timetables x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
       + (SELECT count(*) FROM public.school_homework x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
       + (SELECT count(*) FROM public.school_fee_challans x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
    INTO v_others;
  IF v_students > 0 OR v_others > 0 THEN
    RAISE EXCEPTION 'That section is still used by % student(s) and % other record(s). Rename it instead, or move those records first.', v_students, v_others;
  END IF;
  DELETE FROM public.school_sections
   WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name;
  RETURN jsonb_build_object('section_name', v_name, 'removed', 1);
END;
$$;
REVOKE ALL ON FUNCTION public.remove_class_section(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_class_section(text, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.set_class_section_order(p_class text, p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder sections';
  END IF;
  IF v_class = '' THEN
    RAISE EXCEPTION 'Choose a class first';
  END IF;
  UPDATE public.school_sections s
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(s.class_name) = v_class AND btrim(s.section_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN jsonb_build_object('updated', v_count);
END;
$$;
REVOKE ALL ON FUNCTION public.set_class_section_order(text, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_class_section_order(text, text[]) TO authenticated;
