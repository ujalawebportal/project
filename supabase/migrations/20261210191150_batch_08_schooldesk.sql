CREATE TABLE IF NOT EXISTS public.school_live_classes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_name text NOT NULL,
  section_name text NOT NULL,
  subject_name text NOT NULL,
  lesson_topic text NOT NULL,
  class_date date NOT NULL DEFAULT CURRENT_DATE,
  start_time time NOT NULL,
  duration_minutes integer NOT NULL DEFAULT 40,
  mode text NOT NULL DEFAULT 'video',
  room_id text NOT NULL,
  status text NOT NULL DEFAULT 'pending',
  teacher_id uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  teacher_name text NOT NULL,
  requested_at timestamptz NOT NULL DEFAULT now(),
  approved_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  approved_at timestamptz,
  reviewed_at timestamptz,
  admin_remarks text,
  started_at timestamptz,
  ended_at timestamptz,
  ended_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_live_classes_status_check CHECK (status IN ('pending', 'approved', 'rejected', 'live', 'ended')),
  CONSTRAINT school_live_classes_mode_check CHECK (mode IN ('audio', 'video')),
  CONSTRAINT school_live_classes_duration_check CHECK (duration_minutes BETWEEN 10 AND 240),
  CONSTRAINT school_live_classes_class_check CHECK (length(btrim(class_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_live_classes_section_check CHECK (length(btrim(section_name)) BETWEEN 1 AND 40),
  CONSTRAINT school_live_classes_subject_check CHECK (length(btrim(subject_name)) BETWEEN 1 AND 60),
  CONSTRAINT school_live_classes_topic_check CHECK (length(btrim(lesson_topic)) BETWEEN 2 AND 160),
  CONSTRAINT school_live_classes_room_check CHECK (length(btrim(room_id)) BETWEEN 6 AND 120)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_live_classes_room_key
  ON public.school_live_classes (lower(btrim(room_id)));
CREATE INDEX IF NOT EXISTS school_live_classes_schedule_idx
  ON public.school_live_classes (class_date, start_time);
CREATE INDEX IF NOT EXISTS school_live_classes_status_idx
  ON public.school_live_classes (status, class_date);
CREATE INDEX IF NOT EXISTS school_live_classes_teacher_idx
  ON public.school_live_classes (teacher_id, class_date DESC);
CREATE INDEX IF NOT EXISTS school_live_classes_class_idx
  ON public.school_live_classes (lower(btrim(class_name)), lower(btrim(section_name)), class_date);
CREATE TABLE IF NOT EXISTS public.school_live_class_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  class_id uuid NOT NULL REFERENCES public.school_live_classes(id) ON DELETE CASCADE,
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL,
  joined_at timestamptz NOT NULL DEFAULT now(),
  left_at timestamptz,
  minutes_present integer,
  joined_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_live_class_attendance_minutes_check CHECK (minutes_present IS NULL OR minutes_present >= 0)
);
CREATE UNIQUE INDEX IF NOT EXISTS school_live_class_attendance_key
  ON public.school_live_class_attendance (class_id, student_id);
CREATE INDEX IF NOT EXISTS school_live_class_attendance_student_idx
  ON public.school_live_class_attendance (student_id, joined_at DESC);
CREATE OR REPLACE FUNCTION public.touch_live_class()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF length(btrim(coalesce(NEW.class_name, ''))) = 0
     OR length(btrim(coalesce(NEW.section_name, ''))) = 0
     OR length(btrim(coalesce(NEW.subject_name, ''))) = 0
     OR length(btrim(coalesce(NEW.lesson_topic, ''))) = 0
     OR length(btrim(coalesce(NEW.room_id, ''))) = 0 THEN
    RAISE EXCEPTION 'A live class needs a class, a section, a subject, a topic and a room.';
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS school_live_classes_touch ON public.school_live_classes;
CREATE TRIGGER school_live_classes_touch
BEFORE INSERT OR UPDATE ON public.school_live_classes
FOR EACH ROW EXECUTE FUNCTION public.touch_live_class();
REVOKE EXECUTE ON FUNCTION public.touch_live_class() FROM PUBLIC, anon;
CREATE OR REPLACE FUNCTION public.review_live_class(
  p_class_id uuid,
  p_decision text,
  p_remarks text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_class public.school_live_classes;
  v_decision text := lower(btrim(coalesce(p_decision, '')));
  v_title text;
  v_body text;
  v_teacher_notice integer := 0;
  v_parent_notices integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only an administrator can approve or reject a live class request.';
  END IF;
  IF v_decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'A review decision must be approved or rejected.';
  END IF;
  SELECT * INTO v_class
  FROM public.school_live_classes
  WHERE id = p_class_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That live class request no longer exists.';
  END IF;
  IF v_class.status IN ('live', 'ended') THEN
    RAISE EXCEPTION 'A class that has already run cannot be reviewed again.';
  END IF;
  UPDATE public.school_live_classes
     SET status = v_decision,
         approved_by = CASE WHEN v_decision = 'approved' THEN auth.uid() ELSE NULL END,
         approved_at = CASE WHEN v_decision = 'approved' THEN now() ELSE NULL END,
         reviewed_at = now(),
         admin_remarks = NULLIF(btrim(coalesce(p_remarks, '')), ''),
         updated_at = now()
   WHERE id = p_class_id;
  IF v_decision = 'approved' THEN
    v_title := format('Live class — %s', v_class.subject_name);
    v_body := format(
      '%s has scheduled a %s online class for %s %s on %s at %s. Topic: %s.',
      v_class.teacher_name,
      CASE WHEN v_class.mode = 'audio' THEN 'audio only' ELSE 'audio and video' END,
      v_class.class_name,
      v_class.section_name,
      to_char(v_class.class_date, 'DD Mon YYYY'),
      to_char(v_class.start_time, 'HH12:MI AM'),
      v_class.lesson_topic
    );
    INSERT INTO public.school_portal_notifications
      (student_id, notification_type, title, body, attendance_date, audience, created_by)
    VALUES
      (NULL, 'live_class', v_title, v_body, v_class.class_date, 'staff', auth.uid())
    ON CONFLICT (notification_type, attendance_date) WHERE student_id IS NULL DO NOTHING;
    GET DIAGNOSTICS v_teacher_notice = ROW_COUNT;
    INSERT INTO public.school_portal_notifications
      (student_id, notification_type, title, body, attendance_date, audience, created_by)
    SELECT s.id, 'live_class', v_title, v_body, v_class.class_date, 'parents', auth.uid()
    FROM public.school_students s
    WHERE s.status = 'active'
      AND lower(btrim(s.class_name)) = lower(btrim(v_class.class_name))
      AND lower(btrim(s.section_name)) = lower(btrim(v_class.section_name))
    ON CONFLICT (student_id, notification_type, attendance_date) DO NOTHING;
    GET DIAGNOSTICS v_parent_notices = ROW_COUNT;
  END IF;
  RETURN jsonb_build_object(
    'status', v_decision,
    'teacher_notice', v_teacher_notice,
    'parent_notices', v_parent_notices
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.review_live_class(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_live_class(uuid, text, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.join_live_class(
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
  v_row public.school_live_class_attendance;
BEGIN
  SELECT * INTO v_class FROM public.school_live_classes WHERE id = p_class_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That live class no longer exists.';
  END IF;
  IF v_class.status NOT IN ('approved', 'live') THEN
    RAISE EXCEPTION 'This live class is not open for joining yet.';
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
    RAISE EXCEPTION 'You cannot record attendance for this student.';
  END IF;
  INSERT INTO public.school_live_class_attendance
    (class_id, student_id, student_name, joined_at, joined_by)
  VALUES
    (p_class_id, p_student_id, v_student.full_name, now(), auth.uid())
  ON CONFLICT (class_id, student_id) DO UPDATE
    SET left_at = NULL,
        updated_at = now()
  RETURNING * INTO v_row;
  RETURN jsonb_build_object(
    'ok', true,
    'student_id', v_row.student_id,
    'student_name', v_row.student_name,
    'joined_at', v_row.joined_at
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.join_live_class(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_live_class(uuid, uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.leave_live_class(
  p_class_id uuid,
  p_student_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_row public.school_live_class_attendance;
BEGIN
  SELECT * INTO v_row
  FROM public.school_live_class_attendance
  WHERE class_id = p_class_id AND student_id = p_student_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'This student has not joined the class yet.';
  END IF;
  IF NOT (
    public.is_staff()
    OR v_row.student_id = public.own_student_id()
    OR EXISTS (
      SELECT 1 FROM public.parent_student_links psl
      WHERE psl.parent_user_id = auth.uid() AND psl.student_id = v_row.student_id
    )
  ) THEN
    RAISE EXCEPTION 'You cannot change attendance for this student.';
  END IF;
  UPDATE public.school_live_class_attendance
     SET left_at = now(),
         minutes_present = GREATEST(0, round(EXTRACT(EPOCH FROM (now() - v_row.joined_at)) / 60)::integer),
         updated_at = now()
   WHERE id = v_row.id
  RETURNING * INTO v_row;
  RETURN jsonb_build_object(
    'ok', true,
    'student_id', v_row.student_id,
    'student_name', v_row.student_name,
    'left_at', v_row.left_at,
    'minutes_present', v_row.minutes_present
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.leave_live_class(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.leave_live_class(uuid, uuid) TO authenticated;
ALTER TABLE public.school_live_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.school_live_class_attendance ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.school_live_classes FROM anon, authenticated;
REVOKE ALL ON public.school_live_class_attendance FROM anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.school_live_classes TO authenticated;
GRANT UPDATE (status, started_at, ended_at, ended_by, lesson_topic, subject_name, class_date, start_time, duration_minutes, mode)
  ON public.school_live_classes TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.school_live_class_attendance TO authenticated;
DROP POLICY IF EXISTS "Staff can read live classes" ON public.school_live_classes;
CREATE POLICY "Staff can read live classes"
ON public.school_live_classes FOR SELECT
TO authenticated
USING (is_staff());
DROP POLICY IF EXISTS "Families can read approved live classes" ON public.school_live_classes;
CREATE POLICY "Families can read approved live classes"
ON public.school_live_classes FOR SELECT
TO authenticated
USING (
  status IN ('approved', 'live', 'ended')
  AND EXISTS (
    SELECT 1 FROM public.school_students s
    WHERE s.status = 'active'
      AND lower(btrim(s.class_name)) = lower(btrim(school_live_classes.class_name))
      AND lower(btrim(s.section_name)) = lower(btrim(school_live_classes.section_name))
      AND (
        s.id = public.own_student_id()
        OR EXISTS (
          SELECT 1 FROM public.parent_student_links psl
          WHERE psl.parent_user_id = auth.uid() AND psl.student_id = s.id
        )
      )
  )
);
DROP POLICY IF EXISTS "Teachers can request live classes" ON public.school_live_classes;
CREATE POLICY "Teachers can request live classes"
ON public.school_live_classes FOR INSERT
TO authenticated
WITH CHECK (
  is_exam_staff()
  AND status = 'pending'
  AND approved_at IS NULL
  AND approved_by IS NULL
  AND reviewed_at IS NULL
  AND admin_remarks IS NULL
  AND started_at IS NULL
  AND ended_at IS NULL
);
DROP POLICY IF EXISTS "Teachers can run their own live classes" ON public.school_live_classes;
CREATE POLICY "Teachers can run their own live classes"
ON public.school_live_classes FOR UPDATE
TO authenticated
USING (is_admin() OR (teacher_id = auth.uid() AND approved_at IS NOT NULL))
WITH CHECK (
  is_admin()
  OR (
    teacher_id = auth.uid()
    AND (
      (approved_at IS NULL AND status = 'pending')
      OR (approved_at IS NOT NULL AND status IN ('live', 'ended'))
    )
  )
);
DROP POLICY IF EXISTS "Teachers can cancel their own live class requests" ON public.school_live_classes;
CREATE POLICY "Teachers can cancel their own live class requests"
ON public.school_live_classes FOR DELETE
TO authenticated
USING (is_admin() OR (teacher_id = auth.uid() AND status IN ('pending', 'rejected')));
DROP POLICY IF EXISTS "Staff and families can read live class attendance" ON public.school_live_class_attendance;
CREATE POLICY "Staff and families can read live class attendance"
ON public.school_live_class_attendance FOR SELECT
TO authenticated
USING (
  is_staff()
  OR student_id = public.own_student_id()
  OR EXISTS (
    SELECT 1 FROM public.parent_student_links psl
    WHERE psl.parent_user_id = auth.uid()
      AND psl.student_id = school_live_class_attendance.student_id
  )
);
DROP POLICY IF EXISTS "Staff can record live class attendance" ON public.school_live_class_attendance;
CREATE POLICY "Staff can record live class attendance"
ON public.school_live_class_attendance FOR INSERT
TO authenticated
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "Staff can update live class attendance" ON public.school_live_class_attendance;
CREATE POLICY "Staff can update live class attendance"
ON public.school_live_class_attendance FOR UPDATE
TO authenticated
USING (is_staff())
WITH CHECK (is_staff());
DROP POLICY IF EXISTS "Staff can remove live class attendance" ON public.school_live_class_attendance;
CREATE POLICY "Staff can remove live class attendance"
ON public.school_live_class_attendance FOR DELETE
TO authenticated
USING (is_staff());


DROP POLICY IF EXISTS "Teachers can request live classes" ON public.school_live_classes;
CREATE POLICY "Teachers can request live classes"
ON public.school_live_classes FOR INSERT
TO authenticated
WITH CHECK (
  is_exam_staff()
  AND teacher_id = auth.uid()
  AND status = 'pending'
  AND approved_at IS NULL
  AND approved_by IS NULL
  AND reviewed_at IS NULL
  AND admin_remarks IS NULL
  AND started_at IS NULL
  AND ended_at IS NULL
);


REVOKE EXECUTE ON FUNCTION public.touch_live_class() FROM PUBLIC, anon, authenticated;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_students' AND column_name = 'attendance_summary'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN attendance_summary text;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_students' AND column_name = 'slc_serial_number'
  ) THEN
    ALTER TABLE public.school_students ADD COLUMN slc_serial_number text;
  END IF;
END $$;
GRANT UPDATE (attendance_summary, slc_serial_number) ON public.school_students TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_student_certificates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  certificate_type text NOT NULL,
  certificate_number text,
  slc_serial_number text,
  title text NOT NULL,
  body text NOT NULL,
  issued_on date NOT NULL DEFAULT CURRENT_DATE,
  approval_status text NOT NULL DEFAULT 'pending',
  approved_by uuid,
  approved_at timestamptz,
  issued_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_student_certificates
  DROP CONSTRAINT IF EXISTS school_student_certificates_certificate_type_check;
ALTER TABLE public.school_student_certificates
  ADD CONSTRAINT school_student_certificates_certificate_type_check
  CHECK (certificate_type = ANY (ARRAY[
    'school_leaving', 'transfer', 'birth_dob', 'character', 'bonafide',
    'fee_clearance', 'attempt', 'hope', 'provisional',
    'position_holder', 'merit', 'achievement', 'sports', 'cocurricular',
    'full_attendance'
  ]));
ALTER TABLE public.school_student_certificates
  DROP CONSTRAINT IF EXISTS school_student_certificates_approval_status_check;
ALTER TABLE public.school_student_certificates
  ADD CONSTRAINT school_student_certificates_approval_status_check
  CHECK (approval_status IN ('pending', 'approved'));
CREATE INDEX IF NOT EXISTS school_student_certificates_student_idx
  ON public.school_student_certificates (student_id);
CREATE INDEX IF NOT EXISTS school_student_certificates_issued_idx
  ON public.school_student_certificates (issued_on DESC);
CREATE UNIQUE INDEX IF NOT EXISTS school_student_certificates_number_key
  ON public.school_student_certificates (certificate_number);
ALTER TABLE public.school_student_certificates ENABLE ROW LEVEL SECURITY;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.school_student_certificates FROM authenticated, anon;
GRANT SELECT ON public.school_student_certificates TO authenticated;
DROP POLICY IF EXISTS "Staff and families can read released certificates" ON public.school_student_certificates;
CREATE POLICY "Staff and families can read released certificates"
ON public.school_student_certificates FOR SELECT
TO authenticated
USING (
  public.is_admin()
  OR (
    approval_status = 'approved'
    AND (
      public.is_staff()
      OR EXISTS (
        SELECT 1 FROM public.parent_student_links psl
        WHERE psl.parent_user_id = auth.uid()
          AND psl.student_id = school_student_certificates.student_id
      )
      OR EXISTS (
        SELECT 1 FROM public.user_profiles up
        WHERE up.id = auth.uid()
          AND up.student_id = school_student_certificates.student_id
      )
    )
  )
);
CREATE OR REPLACE FUNCTION public.next_student_certificate_number(
  p_certificate_type text,
  p_year int DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_year int := COALESCE(p_year, EXTRACT(YEAR FROM CURRENT_DATE)::int);
  v_prefix text;
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue student certificates';
  END IF;
  v_prefix := CASE
    WHEN p_certificate_type IN ('school_leaving', 'transfer') THEN 'TUS-SLC-' || v_year::text || '-'
    WHEN p_certificate_type = 'birth_dob' THEN 'TUS-DOB-' || v_year::text || '-'
    ELSE 'TUS-CERT-' || v_year::text || '-'
  END;
  SELECT COALESCE(MAX((regexp_match(certificate_number, '([0-9]+)$'))[1]::int), 0) + 1
    INTO v_next
  FROM public.school_student_certificates
  WHERE certificate_number ~ ('^' || v_prefix || '[0-9]+$');
  RETURN v_prefix || lpad(v_next::text, 3, '0');
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_issue_student_certificate(
  p_student_id uuid,
  p_certificate_type text,
  p_title text,
  p_body text,
  p_slc_serial_number text DEFAULT NULL,
  p_certificate_number text DEFAULT NULL,
  p_issued_on date DEFAULT NULL,
  p_approval_status text DEFAULT 'pending'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_student public.school_students;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'bonafide');
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_number text := nullif(btrim(coalesce(p_certificate_number, '')), '');
  v_serial text := nullif(btrim(coalesce(p_slc_serial_number, '')), '');
  v_status text;
  v_prefix text;
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue student certificates';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF v_student.id IS NULL THEN
    RAISE EXCEPTION 'That student could not be found';
  END IF;
  IF v_type NOT IN (
    'school_leaving', 'transfer', 'birth_dob', 'character', 'bonafide',
    'fee_clearance', 'attempt', 'hope', 'provisional',
    'position_holder', 'merit', 'achievement', 'sports', 'cocurricular',
    'full_attendance'
  ) THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_body IS NULL OR btrim(p_body) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- A certificate is only ever released by an administrator, and this is where that is
  -- enforced: a release requested by anybody else is quietly stored as pending.
  v_status := CASE
    WHEN lower(btrim(coalesce(p_approval_status, 'pending'))) = 'approved'
      AND public.is_admin() THEN 'approved'
    ELSE 'pending'
  END;
  IF v_number IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_student_certificate_number'));
    v_prefix := CASE
      WHEN v_type IN ('school_leaving', 'transfer') THEN 'TUS-SLC-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      WHEN v_type = 'birth_dob' THEN 'TUS-DOB-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      ELSE 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
    END;
    SELECT COALESCE(MAX((regexp_match(certificate_number, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
    FROM public.school_student_certificates
    WHERE certificate_number ~ ('^' || v_prefix || '[0-9]+$');
    v_number := v_prefix || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_student_certificates
    (student_id, certificate_type, certificate_number, slc_serial_number, title, body,
     issued_on, approval_status, approved_by, approved_at, issued_by)
  VALUES
    (p_student_id, v_type, v_number, v_serial, btrim(p_title), btrim(p_body),
     v_issued_on, v_status,
     CASE WHEN v_status = 'approved' THEN auth.uid() END,
     CASE WHEN v_status = 'approved' THEN now() END,
     auth.uid())
  RETURNING * INTO v_row;
  -- The serial number written on a leaving certificate becomes the student's own serial
  -- number when they do not have one yet, so the profile and the certificate agree.
  IF v_serial IS NOT NULL
     AND v_type IN ('school_leaving', 'transfer')
     AND nullif(btrim(coalesce(v_student.slc_serial_number, '')), '') IS NULL THEN
    UPDATE public.school_students
      SET slc_serial_number = v_serial
      WHERE id = p_student_id;
  END IF;
  RETURN to_jsonb(v_row)
  || jsonb_build_object(
    'student_name', v_student.full_name,
    'admission_number', v_student.admission_number,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_decide_student_certificate(
  p_id uuid,
  p_decision text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_decision text := lower(btrim(coalesce(p_decision, '')));
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can approve or hold a student certificate';
  END IF;
  IF v_decision NOT IN ('approve', 'hold') THEN
    RAISE EXCEPTION 'Choose either approve or hold';
  END IF;
  UPDATE public.school_student_certificates
    SET approval_status = CASE WHEN v_decision = 'approve' THEN 'approved' ELSE 'pending' END,
        approved_by = CASE WHEN v_decision = 'approve' THEN auth.uid() END,
        approved_at = CASE WHEN v_decision = 'approve' THEN now() END
    WHERE id = p_id
    RETURNING * INTO v_row;
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'That certificate could not be found';
  END IF;
  RETURN to_jsonb(v_row);
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_delete_student_certificate(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_deleted uuid;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can remove a student certificate';
  END IF;
  DELETE FROM public.school_student_certificates WHERE id = p_id RETURNING id INTO v_deleted;
  IF v_deleted IS NULL THEN
    RAISE EXCEPTION 'That certificate could not be found';
  END IF;
  RETURN jsonb_build_object('id', v_deleted);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.next_student_certificate_number(text, int) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_decide_student_certificate(uuid, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_delete_student_certificate(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.next_student_certificate_number(text, int) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_decide_student_certificate(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_delete_student_certificate(uuid) TO authenticated;


REVOKE SELECT ON public.school_student_certificates FROM anon;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE SELECT ON TABLES FROM anon;


ALTER TABLE public.school_student_certificates
  ADD COLUMN IF NOT EXISTS border_style text NOT NULL DEFAULT 'classic_gold_navy';
ALTER TABLE public.school_student_certificates
  ADD COLUMN IF NOT EXISTS font_style text NOT NULL DEFAULT 'classic_serif';
ALTER TABLE public.school_student_certificates
  DROP CONSTRAINT IF EXISTS school_student_certificates_border_style_check;
ALTER TABLE public.school_student_certificates
  ADD CONSTRAINT school_student_certificates_border_style_check
  CHECK (border_style IN ('classic_gold_navy', 'official_slate', 'royal_emerald', 'modern_geometric', 'plain'));
ALTER TABLE public.school_student_certificates
  DROP CONSTRAINT IF EXISTS school_student_certificates_font_style_check;
ALTER TABLE public.school_student_certificates
  ADD CONSTRAINT school_student_certificates_font_style_check
  CHECK (font_style IN ('classic_serif', 'elegant_playfair', 'modern_sans', 'formal_garamond'));
DROP FUNCTION IF EXISTS public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text);
CREATE OR REPLACE FUNCTION public.admin_issue_student_certificate(
  p_student_id uuid,
  p_certificate_type text,
  p_title text,
  p_body text,
  p_slc_serial_number text DEFAULT NULL,
  p_certificate_number text DEFAULT NULL,
  p_issued_on date DEFAULT NULL,
  p_approval_status text DEFAULT 'pending',
  p_border_style text DEFAULT 'classic_gold_navy',
  p_font_style text DEFAULT 'classic_serif'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_student public.school_students;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'bonafide');
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_number text := nullif(btrim(coalesce(p_certificate_number, '')), '');
  v_serial text := nullif(btrim(coalesce(p_slc_serial_number, '')), '');
  v_border text := nullif(btrim(coalesce(p_border_style, '')), '');
  v_font text := nullif(btrim(coalesce(p_font_style, '')), '');
  v_status text;
  v_prefix text;
  v_next int;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue student certificates';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF v_student.id IS NULL THEN
    RAISE EXCEPTION 'That student could not be found';
  END IF;
  IF v_type NOT IN (
    'school_leaving', 'transfer', 'birth_dob', 'character', 'bonafide',
    'fee_clearance', 'attempt', 'hope', 'provisional',
    'position_holder', 'merit', 'achievement', 'sports', 'cocurricular',
    'full_attendance'
  ) THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_body IS NULL OR btrim(p_body) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- An unknown border or font from a stale screen falls back to the default rather than
  -- failing the save: the wording is the important part, the frame is decoration.
  IF v_border IS NULL OR v_border NOT IN (
    'classic_gold_navy', 'official_slate', 'royal_emerald', 'modern_geometric', 'plain'
  ) THEN
    v_border := 'classic_gold_navy';
  END IF;
  IF v_font IS NULL OR v_font NOT IN (
    'classic_serif', 'elegant_playfair', 'modern_sans', 'formal_garamond'
  ) THEN
    v_font := 'classic_serif';
  END IF;
  -- A certificate is only ever released by an administrator, and this is where that is
  -- enforced: a release requested by anybody else is quietly stored as pending.
  v_status := CASE
    WHEN lower(btrim(coalesce(p_approval_status, 'pending'))) = 'approved'
      AND public.is_admin() THEN 'approved'
    ELSE 'pending'
  END;
  IF v_number IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_student_certificate_number'));
    v_prefix := CASE
      WHEN v_type IN ('school_leaving', 'transfer') THEN 'TUS-SLC-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      WHEN v_type = 'birth_dob' THEN 'TUS-DOB-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      ELSE 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
    END;
    SELECT COALESCE(MAX((regexp_match(certificate_number, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
      FROM public.school_student_certificates
     WHERE certificate_number ~ ('^' || v_prefix || '[0-9]+$');
    v_number := v_prefix || lpad(v_next::text, 3, '0');
  END IF;
  INSERT INTO public.school_student_certificates
    (student_id, certificate_type, certificate_number, slc_serial_number, title, body,
     issued_on, approval_status, approved_by, approved_at, issued_by,
     border_style, font_style)
  VALUES
    (p_student_id, v_type, v_number, v_serial, btrim(p_title), btrim(p_body),
     v_issued_on, v_status,
     CASE WHEN v_status = 'approved' THEN auth.uid() END,
     CASE WHEN v_status = 'approved' THEN now() END,
     auth.uid(),
     v_border, v_font)
  RETURNING * INTO v_row;
  -- The serial number written on a leaving certificate becomes the student's own serial
  -- number when they do not have one yet, so the profile and the certificate agree.
  IF v_serial IS NOT NULL
     AND v_type IN ('school_leaving', 'transfer')
     AND nullif(btrim(coalesce(v_student.slc_serial_number, '')), '') IS NULL THEN
    UPDATE public.school_students
       SET slc_serial_number = v_serial
     WHERE id = p_student_id;
  END IF;
  RETURN to_jsonb(v_row)
    || jsonb_build_object(
      'student_name', v_student.full_name,
      'admission_number', v_student.admission_number,
      'class_name', v_student.class_name,
      'section_name', v_student.section_name
    );
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text, text, text) TO authenticated;


CREATE OR REPLACE FUNCTION public.certificate_verification_code()
RETURNS text
LANGUAGE plpgsql
VOLATILE
SET search_path TO 'public'
AS $function$
DECLARE
  v_alphabet constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  v_code text := '';
  i int;
BEGIN
  FOR i IN 1..6 LOOP
    v_code := v_code || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
  END LOOP;
  RETURN v_code;
END;
$function$;
REVOKE ALL ON FUNCTION public.certificate_verification_code() FROM PUBLIC, anon;
ALTER TABLE public.school_student_certificates
  ADD COLUMN IF NOT EXISTS verification_code text;
UPDATE public.school_student_certificates
SET verification_code = public.certificate_verification_code()
WHERE verification_code IS NULL OR btrim(verification_code) = '';
ALTER TABLE public.school_student_certificates
  ALTER COLUMN verification_code SET DEFAULT public.certificate_verification_code();
CREATE OR REPLACE FUNCTION public.normalize_certificate_verification_code()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.verification_code IS NULL OR btrim(NEW.verification_code) = '' THEN
    NEW.verification_code := public.certificate_verification_code();
  ELSE
    NEW.verification_code := upper(btrim(NEW.verification_code));
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.normalize_certificate_verification_code() FROM PUBLIC, anon;
DROP TRIGGER IF EXISTS trg_normalize_certificate_verification_code ON public.school_student_certificates;
CREATE TRIGGER trg_normalize_certificate_verification_code
BEFORE INSERT OR UPDATE ON public.school_student_certificates
FOR EACH ROW EXECUTE FUNCTION public.normalize_certificate_verification_code();
ALTER TABLE public.school_student_certificates
  ALTER COLUMN verification_code SET NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS school_student_certificates_verification_code_key
  ON public.school_student_certificates (verification_code);
DROP FUNCTION IF EXISTS public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text, text, text);
CREATE OR REPLACE FUNCTION public.admin_issue_student_certificate(
  p_student_id uuid,
  p_certificate_type text,
  p_title text,
  p_body text,
  p_slc_serial_number text DEFAULT NULL,
  p_certificate_number text DEFAULT NULL,
  p_issued_on date DEFAULT NULL,
  p_approval_status text DEFAULT 'pending',
  p_border_style text DEFAULT 'classic_gold_navy',
  p_font_style text DEFAULT 'classic_serif'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_student public.school_students;
  v_type text := coalesce(nullif(btrim(p_certificate_type), ''), 'bonafide');
  v_issued_on date := coalesce(p_issued_on, CURRENT_DATE);
  v_number text := nullif(btrim(coalesce(p_certificate_number, '')), '');
  v_serial text := nullif(btrim(coalesce(p_slc_serial_number, '')), '');
  v_border text := nullif(btrim(coalesce(p_border_style, '')), '');
  v_font text := nullif(btrim(coalesce(p_font_style, '')), '');
  v_status text;
  v_prefix text;
  v_next int;
  v_code text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can issue student certificates';
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = p_student_id;
  IF v_student.id IS NULL THEN
    RAISE EXCEPTION 'That student could not be found';
  END IF;
  IF v_type NOT IN (
    'school_leaving', 'transfer', 'birth_dob', 'character', 'bonafide',
    'fee_clearance', 'attempt', 'hope', 'provisional',
    'position_holder', 'merit', 'achievement', 'sports', 'cocurricular',
    'full_attendance'
  ) THEN
    RAISE EXCEPTION 'Choose a valid certificate type';
  END IF;
  IF p_body IS NULL OR btrim(p_body) = '' THEN
    RAISE EXCEPTION 'The certificate wording cannot be empty';
  END IF;
  -- An unknown border or font from a stale screen falls back to the default rather than
  -- failing the save: the wording is the important part, the frame is decoration.
  IF v_border IS NULL OR v_border NOT IN (
    'classic_gold_navy', 'official_slate', 'royal_emerald', 'modern_geometric', 'plain'
  ) THEN
    v_border := 'classic_gold_navy';
  END IF;
  IF v_font IS NULL OR v_font NOT IN (
    'classic_serif', 'elegant_playfair', 'modern_sans', 'formal_garamond'
  ) THEN
    v_font := 'classic_serif';
  END IF;
  -- A certificate is only ever released by an administrator, and this is where that is
  -- enforced: a release requested by anybody else is quietly stored as pending.
  v_status := CASE
    WHEN lower(btrim(coalesce(p_approval_status, 'pending'))) = 'approved'
      AND public.is_admin() THEN 'approved'
    ELSE 'pending'
  END;
  IF v_number IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext('school_student_certificate_number'));
    v_prefix := CASE
      WHEN v_type IN ('school_leaving', 'transfer') THEN 'TUS-SLC-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      WHEN v_type = 'birth_dob' THEN 'TUS-DOB-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
      ELSE 'TUS-CERT-' || EXTRACT(YEAR FROM v_issued_on)::int::text || '-'
    END;
    SELECT COALESCE(MAX((regexp_match(certificate_number, '([0-9]+)$'))[1]::int), 0) + 1
      INTO v_next
      FROM public.school_student_certificates
     WHERE certificate_number ~ ('^' || v_prefix || '[0-9]+$');
    v_number := v_prefix || lpad(v_next::text, 3, '0');
  END IF;
  -- The printed code is unique, so a clash is retried rather than failing the issue.
  LOOP
    v_code := public.certificate_verification_code();
    EXIT WHEN NOT EXISTS (
      SELECT 1 FROM public.school_student_certificates WHERE verification_code = v_code
    );
  END LOOP;
  INSERT INTO public.school_student_certificates
    (student_id, certificate_type, certificate_number, slc_serial_number, title, body,
     issued_on, approval_status, approved_by, approved_at, issued_by,
     border_style, font_style, verification_code)
  VALUES
    (p_student_id, v_type, v_number, v_serial, btrim(p_title), btrim(p_body),
     v_issued_on, v_status,
     CASE WHEN v_status = 'approved' THEN auth.uid() END,
     CASE WHEN v_status = 'approved' THEN now() END,
     auth.uid(),
     v_border, v_font, v_code)
  RETURNING * INTO v_row;
  -- The serial number written on a leaving certificate becomes the student's own serial
  -- number when they do not have one yet, so the profile and the certificate agree.
  IF v_serial IS NOT NULL
    AND v_type IN ('school_leaving', 'transfer')
    AND nullif(btrim(coalesce(v_student.slc_serial_number, '')), '') IS NULL THEN
    UPDATE public.school_students
       SET slc_serial_number = v_serial
     WHERE id = p_student_id;
  END IF;
  RETURN to_jsonb(v_row)
    || jsonb_build_object(
      'student_name', v_student.full_name,
      'admission_number', v_student.admission_number,
      'class_name', v_student.class_name,
      'section_name', v_student.section_name
    );
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_issue_student_certificate(uuid, text, text, text, text, text, date, text, text, text) TO authenticated;
CREATE OR REPLACE FUNCTION public.verify_student_certificate(p_number text, p_code text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_student public.school_students;
  v_profile public.school_institution_profile;
BEGIN
  SELECT * INTO v_row
    FROM public.school_student_certificates
   WHERE upper(btrim(certificate_number)) = upper(btrim(coalesce(p_number, '')))
     AND upper(btrim(coalesce(verification_code, ''))) = upper(btrim(coalesce(p_code, '')))
     AND approval_status = 'approved';
  IF v_row.id IS NULL THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_student FROM public.school_students WHERE id = v_row.student_id;
  SELECT * INTO v_profile FROM public.school_institution_profile WHERE id = 'default';
  RETURN jsonb_build_object(
    'certificate_number', v_row.certificate_number,
    'certificate_type', v_row.certificate_type,
    'title', v_row.title,
    'issued_on', v_row.issued_on,
    -- The internal status is never exposed: the page only needs to know the certificate
    -- is released, which is the only state that reaches this point anyway.
    'approval_status', 'released',
    'student_name', coalesce(v_student.full_name, 'Student'),
    'admission_number', v_student.admission_number,
    'class_name', v_student.class_name,
    'section_name', v_student.section_name,
    'school_name', coalesce(nullif(btrim(coalesce(v_profile.school_name, '')), ''), 'Ujala Public School'),
    'verified_at', now()
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.verify_student_certificate(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_student_certificate(text, text) TO anon, authenticated;
CREATE OR REPLACE FUNCTION public.regenerate_student_certificate_code(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.school_student_certificates;
  v_code text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can change a certificate code';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_student_certificates WHERE id = p_id) THEN
    RAISE EXCEPTION 'That certificate could not be found';
  END IF;
  LOOP
    v_code := public.certificate_verification_code();
    EXIT WHEN NOT EXISTS (
      SELECT 1 FROM public.school_student_certificates WHERE verification_code = v_code
    );
  END LOOP;
  UPDATE public.school_student_certificates
     SET verification_code = v_code
   WHERE id = p_id
  RETURNING * INTO v_row;
  RETURN to_jsonb(v_row);
END;
$function$;
REVOKE ALL ON FUNCTION public.regenerate_student_certificate_code(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.regenerate_student_certificate_code(uuid) TO authenticated;


ALTER TABLE public.school_institution_profile
  ADD COLUMN IF NOT EXISTS psra_logo_url text NOT NULL DEFAULT '';
