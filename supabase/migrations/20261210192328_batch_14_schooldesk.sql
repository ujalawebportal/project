CREATE TABLE IF NOT EXISTS public.school_staff_meetings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  meeting_date date NOT NULL,
  start_time text NOT NULL DEFAULT '10:00',
  mode text NOT NULL DEFAULT 'in_person' CHECK (mode IN ('in_person', 'online')),
  room_id text,
  status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'live', 'ended', 'cancelled')),
  minutes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_staff_meetings ENABLE ROW LEVEL SECURITY;
CREATE OR REPLACE FUNCTION public.can_manage_staff_meetings()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role IN ('admin', 'office_assistant') AND status = 'active'
  );
$function$;
GRANT SELECT ON public.school_staff_meetings TO authenticated;
DROP POLICY IF EXISTS "staff_meetings_select" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_select"
ON public.school_staff_meetings FOR SELECT
TO authenticated USING (true);
DROP POLICY IF EXISTS "staff_meetings_insert" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_insert"
ON public.school_staff_meetings FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "staff_meetings_update" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_update"
ON public.school_staff_meetings FOR UPDATE
TO authenticated USING (public.can_manage_staff_meetings()) WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "staff_meetings_delete" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_delete"
ON public.school_staff_meetings FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());
CREATE TABLE IF NOT EXISTS public.school_staff_meeting_attendance (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  meeting_id uuid NOT NULL REFERENCES public.school_staff_meetings(id) ON DELETE CASCADE,
  staff_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  staff_name text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'present' CHECK (status IN ('present', 'late', 'absent')),
  marked_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (meeting_id, staff_user_id)
);
ALTER TABLE public.school_staff_meeting_attendance ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_meeting_attendance TO authenticated;
DROP POLICY IF EXISTS "meeting_attendance_select" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_select"
ON public.school_staff_meeting_attendance FOR SELECT
TO authenticated USING (true);
DROP POLICY IF EXISTS "meeting_attendance_insert" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_insert"
ON public.school_staff_meeting_attendance FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "meeting_attendance_update" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_update"
ON public.school_staff_meeting_attendance FOR UPDATE
TO authenticated USING (public.can_manage_staff_meetings()) WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "meeting_attendance_delete" ON public.school_staff_meeting_attendance;
CREATE POLICY "meeting_attendance_delete"
ON public.school_staff_meeting_attendance FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());
CREATE TABLE IF NOT EXISTS public.school_staff_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  meeting_id uuid REFERENCES public.school_staff_meetings(id) ON DELETE CASCADE,
  assigned_to uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assigned_to_name text NOT NULL DEFAULT '',
  description text NOT NULL,
  due_date date NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'completed')),
  completed_at timestamptz,
  assigned_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  assigned_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_staff_tasks ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_staff_tasks TO authenticated;
DROP POLICY IF EXISTS "staff_tasks_select" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_select"
ON public.school_staff_tasks FOR SELECT
TO authenticated USING (true);
DROP POLICY IF EXISTS "staff_tasks_insert" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_insert"
ON public.school_staff_tasks FOR INSERT
TO authenticated WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "staff_tasks_update" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_update"
ON public.school_staff_tasks FOR UPDATE
TO authenticated
USING (public.can_manage_staff_meetings() OR assigned_to = auth.uid())
WITH CHECK (public.can_manage_staff_meetings() OR assigned_to = auth.uid());
DROP POLICY IF EXISTS "staff_tasks_delete" ON public.school_staff_tasks;
CREATE POLICY "staff_tasks_delete"
ON public.school_staff_tasks FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());
CREATE INDEX IF NOT EXISTS idx_staff_meetings_date ON public.school_staff_meetings(meeting_date);
CREATE INDEX IF NOT EXISTS idx_staff_meetings_status ON public.school_staff_meetings(status);
CREATE INDEX IF NOT EXISTS idx_meeting_attendance_meeting ON public.school_staff_meeting_attendance(meeting_id);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_assigned_to ON public.school_staff_tasks(assigned_to);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_meeting ON public.school_staff_tasks(meeting_id);
CREATE INDEX IF NOT EXISTS idx_staff_tasks_status ON public.school_staff_tasks(status);
REVOKE EXECUTE ON FUNCTION public.can_manage_staff_meetings() FROM PUBLIC, anon;


DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'admin_broadcast_messages' AND column_name = 'image_url'
  ) THEN
    ALTER TABLE admin_broadcast_messages ADD COLUMN image_url text;
  END IF;
END $$;


CREATE TABLE IF NOT EXISTS school_appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid,
  requester_name text NOT NULL DEFAULT '',
  requester_user_id uuid DEFAULT auth.uid(),
  meet_with text NOT NULL DEFAULT 'principal',
  preferred_date date NOT NULL,
  preferred_time text NOT NULL DEFAULT '',
  reason text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'pending',
  admin_note text,
  decided_at timestamptz,
  decided_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_appointments ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_appointments TO authenticated;
DROP POLICY IF EXISTS "appt_select_own_or_admin" ON school_appointments;
CREATE POLICY "appt_select_own_or_admin"
ON school_appointments FOR SELECT
TO authenticated
USING (
  requester_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
);
DROP POLICY IF EXISTS "appt_insert_self" ON school_appointments;
CREATE POLICY "appt_insert_self"
ON school_appointments FOR INSERT
TO authenticated
WITH CHECK (requester_user_id = auth.uid());
DROP POLICY IF EXISTS "appt_update_admin" ON school_appointments;
CREATE POLICY "appt_update_admin"
ON school_appointments FOR UPDATE
TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'))
WITH CHECK (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'));
DROP POLICY IF EXISTS "appt_delete_admin" ON school_appointments;
CREATE POLICY "appt_delete_admin"
ON school_appointments FOR DELETE
TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin'));
CREATE INDEX IF NOT EXISTS idx_school_appointments_status ON school_appointments(status);
CREATE INDEX IF NOT EXISTS idx_school_appointments_requester ON school_appointments(requester_user_id);


DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'confirmed_date') THEN
    ALTER TABLE school_appointments ADD COLUMN confirmed_date date;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'confirmed_time') THEN
    ALTER TABLE school_appointments ADD COLUMN confirmed_time text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'venue') THEN
    ALTER TABLE school_appointments ADD COLUMN venue text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_name = 'school_appointments' AND column_name = 'target_user_id') THEN
    ALTER TABLE school_appointments ADD COLUMN target_user_id uuid;
  END IF;
END $$;
DROP POLICY IF EXISTS "appt_update_admin" ON school_appointments;
DROP POLICY IF EXISTS "appt_update_admin_or_target" ON school_appointments;
CREATE POLICY "appt_update_admin_or_target"
ON school_appointments FOR UPDATE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
)
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
);
DROP POLICY IF EXISTS "appt_select_own_or_admin" ON school_appointments;
DROP POLICY IF EXISTS "appt_select_own_or_admin_or_target" ON school_appointments;
CREATE POLICY "appt_select_own_or_admin_or_target"
ON school_appointments FOR SELECT
TO authenticated
USING (
  requester_user_id = auth.uid()
  OR EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid() AND up.role = 'admin')
  OR target_user_id = auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_school_appointments_target ON school_appointments(target_user_id);
CREATE TABLE IF NOT EXISTS school_appointment_availability (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id uuid NOT NULL DEFAULT auth.uid(),
  owner_role text NOT NULL DEFAULT 'principal',
  available_days text[] NOT NULL DEFAULT '{}',
  start_time text NOT NULL DEFAULT '',
  end_time text NOT NULL DEFAULT '',
  note text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_appointment_availability ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_appointment_availability TO authenticated;
DROP POLICY IF EXISTS "avail_select_all" ON school_appointment_availability;
CREATE POLICY "avail_select_all"
ON school_appointment_availability FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "avail_insert_own" ON school_appointment_availability;
CREATE POLICY "avail_insert_own"
ON school_appointment_availability FOR INSERT
TO authenticated
WITH CHECK (owner_user_id = auth.uid());
DROP POLICY IF EXISTS "avail_update_own" ON school_appointment_availability;
CREATE POLICY "avail_update_own"
ON school_appointment_availability FOR UPDATE
TO authenticated
USING (owner_user_id = auth.uid())
WITH CHECK (owner_user_id = auth.uid());
DROP POLICY IF EXISTS "avail_delete_own" ON school_appointment_availability;
CREATE POLICY "avail_delete_own"
ON school_appointment_availability FOR DELETE
TO authenticated
USING (owner_user_id = auth.uid());
CREATE TABLE IF NOT EXISTS school_uniforms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  season text NOT NULL,
  gender text NOT NULL,
  description text NOT NULL DEFAULT '',
  image_url text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_uniforms ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_uniforms TO authenticated;
DROP POLICY IF EXISTS "uniform_select_all" ON school_uniforms;
CREATE POLICY "uniform_select_all"
ON school_uniforms FOR SELECT
TO authenticated
USING (true);
DROP POLICY IF EXISTS "uniform_insert_admin" ON school_uniforms;
CREATE POLICY "uniform_insert_admin"
ON school_uniforms FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);
DROP POLICY IF EXISTS "uniform_update_admin" ON school_uniforms;
CREATE POLICY "uniform_update_admin"
ON school_uniforms FOR UPDATE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
)
WITH CHECK (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);
DROP POLICY IF EXISTS "uniform_delete_admin" ON school_uniforms;
CREATE POLICY "uniform_delete_admin"
ON school_uniforms FOR DELETE
TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = auth.uid()
    AND up.role IN ('admin', 'office_assistant', 'accountant'))
);


CREATE OR REPLACE FUNCTION public.auth_use_default_password(p_username text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $$
BEGIN
  UPDATE auth.users
     SET encrypted_password = crypt('schooldesk123', gen_salt('bf')),
         updated_at = now()
   WHERE email = lower(btrim(p_username)) || '@schooldesk.local';
END $$;
REVOKE EXECUTE ON FUNCTION public.auth_use_default_password(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.auth_use_default_password(text) TO anon, authenticated;


CREATE TABLE IF NOT EXISTS public.school_wall_of_fame (
  slot text PRIMARY KEY CHECK (slot IN ('junior', 'senior')),
  full_name text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  description text NOT NULL DEFAULT '',
  photo_url text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_wall_of_fame ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Signed-in users can view wall of fame" ON public.school_wall_of_fame;
CREATE POLICY "Signed-in users can view wall of fame"
ON public.school_wall_of_fame FOR SELECT
TO authenticated
USING (true);
GRANT SELECT ON public.school_wall_of_fame TO authenticated;
CREATE OR REPLACE FUNCTION public.wall_of_fame_upsert(
  p_slot text,
  p_full_name text,
  p_class_name text,
  p_description text,
  p_photo_url text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND status = 'active'
      AND role IN ('admin', 'office_assistant', 'accountant')
  ) THEN
    RAISE EXCEPTION 'Only the administrator, office assistant or accountant can edit the Wall of Fame';
  END IF;
  IF p_slot NOT IN ('junior', 'senior') THEN
    RAISE EXCEPTION 'That Wall of Fame card does not exist';
  END IF;
  INSERT INTO public.school_wall_of_fame (slot, full_name, class_name, description, photo_url, updated_at)
  VALUES (p_slot, btrim(p_full_name), btrim(p_class_name), btrim(p_description), p_photo_url, now())
  ON CONFLICT (slot) DO UPDATE SET
    full_name = EXCLUDED.full_name,
    class_name = EXCLUDED.class_name,
    description = EXCLUDED.description,
    photo_url = EXCLUDED.photo_url,
    updated_at = now();
END $$;
REVOKE EXECUTE ON FUNCTION public.wall_of_fame_upsert(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.wall_of_fame_upsert(text, text, text, text, text) TO authenticated;


CREATE TABLE IF NOT EXISTS school_question_papers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL DEFAULT 'Question paper',
  subject text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  time_allowed text NOT NULL DEFAULT '',
  total_marks text NOT NULL DEFAULT '',
  instructions jsonb NOT NULL DEFAULT '[]'::jsonb,
  sections jsonb NOT NULL DEFAULT '[]'::jsonb,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'sealed', 'released')),
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_by_name text NOT NULL DEFAULT '',
  created_by_role text NOT NULL DEFAULT '',
  sealed_at timestamptz,
  sealed_by_name text,
  released_at timestamptz,
  released_by_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS school_paper_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  paper_id uuid REFERENCES school_question_papers(id) ON DELETE SET NULL,
  action text NOT NULL,
  detail text NOT NULL DEFAULT '',
  actor_id uuid,
  actor_name text NOT NULL DEFAULT '',
  actor_role text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE school_question_papers ENABLE ROW LEVEL SECURITY;
ALTER TABLE school_paper_audit_log ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON school_question_papers TO authenticated;
GRANT SELECT ON school_paper_audit_log TO authenticated;
DROP POLICY IF EXISTS "papers_select_admin_all" ON school_question_papers;
CREATE POLICY "papers_select_admin_all" ON school_question_papers
FOR SELECT TO authenticated
USING (
  EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  OR (created_by = auth.uid() AND status <> 'sealed')
);
DROP POLICY IF EXISTS "papers_insert_own_draft" ON school_question_papers;
CREATE POLICY "papers_insert_own_draft" ON school_question_papers
FOR INSERT TO authenticated
WITH CHECK (created_by = auth.uid() AND status = 'draft');
DROP POLICY IF EXISTS "papers_update_own_draft" ON school_question_papers;
CREATE POLICY "papers_update_own_draft" ON school_question_papers
FOR UPDATE TO authenticated
USING (created_by = auth.uid() AND status <> 'sealed')
WITH CHECK (created_by = auth.uid() AND status <> 'sealed');
DROP POLICY IF EXISTS "papers_delete_own_draft" ON school_question_papers;
CREATE POLICY "papers_delete_own_draft" ON school_question_papers
FOR DELETE TO authenticated
USING (created_by = auth.uid() AND status <> 'sealed');
DROP POLICY IF EXISTS "audit_select_admin" ON school_paper_audit_log;
CREATE POLICY "audit_select_admin" ON school_paper_audit_log
FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = auth.uid() AND p.role = 'admin'));
CREATE OR REPLACE FUNCTION papervault_caller_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, auth AS $$
  SELECT role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
$$;
CREATE OR REPLACE FUNCTION papervault_is_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, auth AS $$
  SELECT COALESCE((SELECT role = 'admin' FROM user_profiles WHERE id = auth.uid() LIMIT 1), false);
$$;
CREATE OR REPLACE FUNCTION papervault_log(p_paper_id uuid, p_action text, p_detail text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
DECLARE
  v_name text;
  v_role text;
BEGIN
  SELECT full_name, role INTO v_name, v_role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
  INSERT INTO school_paper_audit_log (paper_id, action, detail, actor_id, actor_name, actor_role)
  VALUES (p_paper_id, p_action, p_detail, auth.uid(), COALESCE(v_name, 'Unknown'), COALESCE(v_role, ''));
END;
$$;
CREATE OR REPLACE FUNCTION papervault_update_paper(
  p_id uuid, p_title text, p_subject text, p_class_name text, p_time_allowed text,
  p_total_marks text, p_instructions jsonb, p_sections jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF papervault_caller_role() IS NULL THEN
    RAISE EXCEPTION 'not signed in';
  END IF;
  UPDATE school_question_papers
  SET title = p_title, subject = p_subject, class_name = p_class_name,
      time_allowed = p_time_allowed, total_marks = p_total_marks,
      instructions = p_instructions, sections = p_sections, updated_at = now()
  WHERE id = p_id
    AND (created_by = auth.uid() AND status <> 'sealed')
  ;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'paper not found, or you may not edit it';
  END IF;
  PERFORM papervault_log(p_id, 'edit', 'Paper details edited');
END;
$$;
CREATE OR REPLACE FUNCTION papervault_seal_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
DECLARE
  v_owner uuid;
  v_role text;
  v_name text;
BEGIN
  SELECT full_name, role INTO v_name, v_role FROM user_profiles WHERE id = auth.uid() LIMIT 1;
  IF v_role IS NULL THEN RAISE EXCEPTION 'not signed in'; END IF;
  SELECT created_by INTO v_owner FROM school_question_papers WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'paper not found'; END IF;
  IF v_role <> 'admin' AND NOT (v_role = 'teacher' AND v_owner = auth.uid()) THEN
    RAISE EXCEPTION 'only the administrator or the paper''s own teacher can seal it';
  END IF;
  UPDATE school_question_papers
  SET status = 'sealed', sealed_at = now(), sealed_by_name = COALESCE(v_name, '')
  WHERE id = p_id;
  PERFORM papervault_log(p_id, 'seal', 'Paper sealed and submitted to the Principal');
END;
$$;
CREATE OR REPLACE FUNCTION papervault_release_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF NOT papervault_is_admin() THEN
    RAISE EXCEPTION 'only the administrator can release a sealed paper';
  END IF;
  UPDATE school_question_papers
  SET status = 'released', released_at = now(),
      released_by_name = COALESCE((SELECT full_name FROM user_profiles WHERE id = auth.uid() LIMIT 1), '')
  WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'paper not found'; END IF;
  PERFORM papervault_log(p_id, 'release', 'Sealed paper released back to the vault');
END;
$$;
CREATE OR REPLACE FUNCTION papervault_delete_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  IF NOT papervault_is_admin() THEN
    RAISE EXCEPTION 'only the administrator can remove a paper from the vault';
  END IF;
  PERFORM papervault_log(p_id, 'delete', 'Paper removed from the vault');
  DELETE FROM school_question_papers WHERE id = p_id;
END;
$$;
CREATE OR REPLACE FUNCTION papervault_reseal_paper(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth AS $$
BEGIN
  PERFORM papervault_seal_paper(p_id);
END;
$$;
REVOKE EXECUTE ON FUNCTION papervault_caller_role() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_is_admin() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_log(uuid, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_update_paper(uuid, text, text, text, text, text, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_seal_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_release_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_delete_paper(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION papervault_reseal_paper(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papervault_update_paper(uuid, text, text, text, text, text, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_seal_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_release_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_delete_paper(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION papervault_reseal_paper(uuid) TO authenticated;


ALTER TABLE public.school_staff_meetings
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'pending';
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'staff_meetings_approval_status_check'
  ) THEN
    ALTER TABLE public.school_staff_meetings
      ADD CONSTRAINT staff_meetings_approval_status_check
      CHECK (approval_status IN ('pending', 'approved', 'rejected'));
  END IF;
END $$;
ALTER TABLE public.school_staff_meetings
  ADD COLUMN IF NOT EXISTS approved_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;
ALTER TABLE public.school_staff_meetings
  ADD COLUMN IF NOT EXISTS approved_by_name text NOT NULL DEFAULT '';
ALTER TABLE public.school_staff_meetings
  ADD COLUMN IF NOT EXISTS approved_at timestamptz;
UPDATE public.school_staff_meetings SET approval_status = 'approved' WHERE approval_status = 'pending';
CREATE OR REPLACE FUNCTION public.staff_meeting_set_approval()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_role text;
BEGIN
  SELECT role INTO v_role FROM public.user_profiles WHERE id = NEW.created_by;
  IF v_role = 'admin' THEN
    NEW.approval_status := 'approved';
  ELSE
    NEW.approval_status := 'pending';
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS staff_meeting_set_approval_trigger ON public.school_staff_meetings;
CREATE TRIGGER staff_meeting_set_approval_trigger
BEFORE INSERT ON public.school_staff_meetings
FOR EACH ROW EXECUTE FUNCTION public.staff_meeting_set_approval();
DROP POLICY IF EXISTS "staff_meetings_select" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_select"
ON public.school_staff_meetings FOR SELECT
TO authenticated
USING (public.can_manage_staff_meetings() OR approval_status <> 'pending');
CREATE OR REPLACE FUNCTION public.approve_staff_meeting(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role = 'admin' AND status = 'active'
  ) THEN
    RETURN jsonb_build_object('error', 'Only an administrator can approve meetings.');
  END IF;
  SELECT full_name INTO v_name FROM public.user_profiles WHERE id = auth.uid();
  UPDATE public.school_staff_meetings
  SET approval_status = 'approved',
      approved_by = auth.uid(),
      approved_by_name = COALESCE(v_name, 'Administrator'),
      approved_at = now(),
      updated_at = now()
  WHERE id = p_id AND approval_status = 'pending';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'This meeting is no longer waiting for approval.');
  END IF;
  RETURN jsonb_build_object('ok', true);
END;
$function$;
CREATE OR REPLACE FUNCTION public.reject_staff_meeting(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid() AND role = 'admin' AND status = 'active'
  ) THEN
    RETURN jsonb_build_object('error', 'Only an administrator can decline meetings.');
  END IF;
  SELECT full_name INTO v_name FROM public.user_profiles WHERE id = auth.uid();
  UPDATE public.school_staff_meetings
  SET approval_status = 'rejected',
      status = 'cancelled',
      approved_by = auth.uid(),
      approved_by_name = COALESCE(v_name, 'Administrator'),
      approved_at = now(),
      updated_at = now()
  WHERE id = p_id AND approval_status = 'pending';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'This meeting is no longer waiting for approval.');
  END IF;
  RETURN jsonb_build_object('ok', true);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.approve_staff_meeting(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.reject_staff_meeting(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_staff_meeting(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reject_staff_meeting(uuid) TO authenticated;
CREATE TABLE IF NOT EXISTS public.school_staff_meeting_agenda_suggestions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  meeting_id uuid NOT NULL REFERENCES public.school_staff_meetings(id) ON DELETE CASCADE,
  suggested_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  suggested_by_name text NOT NULL DEFAULT '',
  suggestion text NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'included', 'dismissed')),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.school_staff_meeting_agenda_suggestions ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.school_staff_meeting_agenda_suggestions TO authenticated;
DROP POLICY IF EXISTS "agenda_suggestions_select" ON public.school_staff_meeting_agenda_suggestions;
CREATE POLICY "agenda_suggestions_select"
ON public.school_staff_meeting_agenda_suggestions FOR SELECT
TO authenticated USING (true);
DROP POLICY IF EXISTS "agenda_suggestions_insert" ON public.school_staff_meeting_agenda_suggestions;
CREATE POLICY "agenda_suggestions_insert"
ON public.school_staff_meeting_agenda_suggestions FOR INSERT
TO authenticated
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE id = auth.uid()
      AND role IN ('admin', 'office_assistant', 'teacher', 'accountant', 'support_staff')
      AND status = 'active'
  )
);
DROP POLICY IF EXISTS "agenda_suggestions_update" ON public.school_staff_meeting_agenda_suggestions;
CREATE POLICY "agenda_suggestions_update"
ON public.school_staff_meeting_agenda_suggestions FOR UPDATE
TO authenticated
USING (public.can_manage_staff_meetings())
WITH CHECK (public.can_manage_staff_meetings());
DROP POLICY IF EXISTS "agenda_suggestions_delete" ON public.school_staff_meeting_agenda_suggestions;
CREATE POLICY "agenda_suggestions_delete"
ON public.school_staff_meeting_agenda_suggestions FOR DELETE
TO authenticated USING (public.can_manage_staff_meetings());
CREATE INDEX IF NOT EXISTS idx_agenda_suggestions_meeting
ON public.school_staff_meeting_agenda_suggestions(meeting_id);


CREATE OR REPLACE FUNCTION public.fetch_pending_approvals()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
v_concessions jsonb;
v_gate_passes jsonb;
v_live_classes jsonb;
v_gallery jsonb;
v_withdrawals jsonb;
v_certificates jsonb;
v_meetings jsonb;
v_counts jsonb;
BEGIN
IF NOT is_admin() THEN
RETURN jsonb_build_object('error', 'not_admin');
END IF;
SELECT COALESCE(jsonb_agg(row_to_json(c)::jsonb ORDER BY c.requested_at DESC), '[]'::jsonb)
INTO v_concessions
FROM (
SELECT
s.id,
s.full_name AS student_name,
s.class_name,
s.section_name,
s.admission_number,
s.fee_concession_category AS category,
s.fee_concession_percentage,
s.fee_concession_amount,
s.fee_balance,
s.concession_approved_at AS requested_at
FROM school_students s
WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
AND COALESCE(btrim(s.fee_concession_category), '') <> ''
ORDER BY s.full_name
LIMIT 200
) c;
SELECT COALESCE(jsonb_agg(row_to_json(g)::jsonb ORDER BY g.requested_at DESC), '[]'::jsonb)
INTO v_gate_passes
FROM (
SELECT
l.id,
l.student_id,
s.full_name AS student_name,
s.class_name,
s.section_name,
l.gate_pass_id,
l.leave_date,
l.exit_time,
l.reason,
l.request_mode,
l.created_at AS requested_at
FROM school_half_day_leaves l
LEFT JOIN school_students s ON s.id = l.student_id
WHERE l.approval_status = 'pending'
ORDER BY l.created_at DESC
LIMIT 200
) g;
SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.requested_at DESC), '[]'::jsonb)
INTO v_live_classes
FROM (
SELECT
lc.id,
lc.class_name,
lc.section_name,
lc.subject_name,
lc.lesson_topic,
lc.teacher_name,
lc.class_date,
lc.start_time,
lc.duration_minutes,
lc.mode,
COALESCE(lc.requested_at, lc.created_at) AS requested_at
FROM school_live_classes lc
WHERE lc.status = 'pending'
ORDER BY lc.created_at DESC
LIMIT 200
) v;
SELECT COALESCE(jsonb_agg(row_to_json(m)::jsonb ORDER BY m.requested_at DESC), '[]'::jsonb)
INTO v_gallery
FROM (
SELECT
gm.id,
gm.target_type,
gm.student_id,
gm.student_name,
gm.class_name,
gm.section_name,
gm.title,
gm.media_type,
true AS has_media,
gm.uploader_name,
gm.uploader_role,
gm.created_at AS requested_at
FROM school_gallery_media gm
WHERE gm.status = 'pending'
ORDER BY gm.created_at DESC
LIMIT 200
) m;
SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY w.requested_at DESC), '[]'::jsonb)
INTO v_withdrawals
FROM (
SELECT
s.id,
s.full_name AS student_name,
s.class_name,
s.section_name,
s.admission_number,
COALESCE(s.leaving_status, 'Inactive') AS leaving_status,
s.leaving_date,
s.leaving_reason,
s.leaving_certificate_number,
s.slc_serial_number,
s.fee_balance,
s.leaving_date::timestamptz AS requested_at
FROM school_students s
WHERE s.status IN ('withdrawn', 'promoted')
ORDER BY s.leaving_date DESC NULLS LAST
LIMIT 200
) w;
SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.requested_at DESC), '[]'::jsonb)
INTO v_certificates
FROM (
SELECT
c.id,
c.student_id,
s.full_name AS student_name,
s.class_name,
s.section_name,
c.certificate_type,
c.certificate_number,
c.title,
c.issued_on,
c.issued_by,
COALESCE(c.created_at, c.issued_on::timestamptz) AS requested_at
FROM school_student_certificates c
LEFT JOIN school_students s ON s.id = c.student_id
WHERE c.approval_status = 'pending'
ORDER BY c.created_at DESC
LIMIT 200
) t;
SELECT COALESCE(jsonb_agg(row_to_json(q)::jsonb ORDER BY q.requested_at DESC), '[]'::jsonb)
INTO v_meetings
FROM (
SELECT
sm.id,
sm.title,
sm.meeting_date,
sm.start_time,
sm.mode,
sm.created_by_name,
sm.created_at AS requested_at
FROM school_staff_meetings sm
WHERE sm.approval_status = 'pending'
ORDER BY sm.created_at DESC
LIMIT 200
) q;
v_counts := jsonb_build_object(
'concessions', jsonb_array_length(v_concessions),
'gate_passes', jsonb_array_length(v_gate_passes),
'live_classes', jsonb_array_length(v_live_classes),
'gallery', jsonb_array_length(v_gallery),
'withdrawals', jsonb_array_length(v_withdrawals),
'certificates', jsonb_array_length(v_certificates),
'meetings', jsonb_array_length(v_meetings)
);
RETURN jsonb_build_object(
'counts', v_counts,
'total',
jsonb_array_length(v_concessions) + jsonb_array_length(v_gate_passes)
+ jsonb_array_length(v_live_classes) + jsonb_array_length(v_gallery)
+ jsonb_array_length(v_withdrawals) + jsonb_array_length(v_certificates)
+ jsonb_array_length(v_meetings),
'concessions', v_concessions,
'gate_passes', v_gate_passes,
'live_classes', v_live_classes,
'gallery', v_gallery,
'withdrawals', v_withdrawals,
'certificates', v_certificates,
'meetings', v_meetings
);
END;
$function$;
CREATE OR REPLACE FUNCTION public.fetch_pending_approval_counts()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
v_counts jsonb;
BEGIN
IF NOT is_admin() THEN
RETURN jsonb_build_object('error', 'not_admin');
END IF;
v_counts := jsonb_build_object(
'concessions', (
SELECT count(*) FROM school_students s
WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
AND COALESCE(btrim(s.fee_concession_category), '') <> ''
),
'gate_passes', (SELECT count(*) FROM school_half_day_leaves WHERE approval_status = 'pending'),
'live_classes', (SELECT count(*) FROM school_live_classes WHERE status = 'pending'),
'gallery', (SELECT count(*) FROM school_gallery_media WHERE status = 'pending'),
'withdrawals', (SELECT count(*) FROM school_students WHERE status IN ('withdrawn', 'promoted')),
'certificates', (SELECT count(*) FROM school_student_certificates WHERE approval_status = 'pending'),
'meetings', (SELECT count(*) FROM school_staff_meetings WHERE approval_status = 'pending')
);
RETURN v_counts || jsonb_build_object(
'total',
(v_counts ->> 'concessions')::int + (v_counts ->> 'gate_passes')::int
+ (v_counts ->> 'live_classes')::int + (v_counts ->> 'gallery')::int
+ (v_counts ->> 'withdrawals')::int + (v_counts ->> 'certificates')::int
+ (v_counts ->> 'meetings')::int
);
END;
$function$;
