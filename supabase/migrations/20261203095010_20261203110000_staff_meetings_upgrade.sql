/*
# Staff & Teachers Meeting module upgrade

1. Meeting approval workflow
- Adds `approval_status` ('pending' | 'approved' | 'rejected'), `approved_by`, `approved_by_name`
  and `approved_at` to `school_staff_meetings`.
- A BEFORE INSERT trigger marks meetings created by an administrator as 'approved' and
  meetings created by an office assistant as 'pending'.
- Existing meetings (created before this feature) are backfilled to 'approved' so nothing
  already scheduled disappears from staff dashboards.
- SELECT policy is tightened: pending meetings are visible only to admins and office
  assistants, so staff see a meeting only once it has been approved.
- New SECURITY DEFINER functions `approve_staff_meeting` and `reject_staff_meeting`
  (admin-only) approve or decline a pending meeting.

2. Pre-meeting agenda suggestions
- New table `school_staff_meeting_agenda_suggestions`: invited staff (teachers, accountant)
  suggest agenda points on an upcoming meeting; admins and office assistants mark each
  suggestion 'included' or 'dismissed'.
- RLS: all workspace staff can read and submit; only admins/office assistants can change
  or remove suggestions.

3. Security
- RLS enabled on the new table, one policy per verb, grants to `authenticated` only.
- Approve/reject functions revoked from PUBLIC and anon, granted to `authenticated`.
*/

-- 1a. Approval columns on meetings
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

-- Meetings that existed before this feature stay visible to everyone.
UPDATE public.school_staff_meetings SET approval_status = 'approved' WHERE approval_status = 'pending';

-- 1b. Creator decides the starting approval status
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

-- 1c. Pending meetings are hidden from everyone except admins and office assistants
DROP POLICY IF EXISTS "staff_meetings_select" ON public.school_staff_meetings;
CREATE POLICY "staff_meetings_select"
ON public.school_staff_meetings FOR SELECT
TO authenticated
USING (public.can_manage_staff_meetings() OR approval_status <> 'pending');

-- 1d. Admin-only approve / reject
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

-- 2. Agenda suggestions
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
