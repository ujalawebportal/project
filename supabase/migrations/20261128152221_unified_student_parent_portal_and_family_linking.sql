/*
# Unified Student / Parent portal and automatic family linking

## 1. Why this migration exists
The school previously kept two separate portal account types: "student" (a child signing
in with their admission number) and "parent" (a guardian signing in with their mobile
number). In practice a family wants one place to see every child, and the office was
maintaining two logins for the same household.

This migration merges the two into a single account type, `student_parent`, and teaches
the database to work out for itself which children belong to the same family.

## 2. The new account type
- `user_profiles.role` now also accepts `student_parent`.
- The older values `parent` and `student` remain valid so existing accounts keep working
  and are not orphaned. The portal treats all three the same way.
- A `student_parent` account may optionally point at a student record through the existing
  `user_profiles.student_id` column (a child's own login) and may also be linked to several
  children through the existing `parent_student_links` table (a guardian's login).

## 3. Family signals — how a brother or sister is recognised
A child's "family signals" are the normalised digits found on their record in these fields:
`fathers_cnic`, `guardian_cnic`, `guardian_phone`, `father_contact_number`,
`messaging_number`, `whatsapp_number`.

Normalisation (`public.family_signal`) turns a typed number into one canonical form:
- keep digits only (spaces, dashes and brackets are removed),
- strip an international Pakistan prefix (`0092…`, `92…`) when it is present,
- strip leading zeros,
- keep the value only when at least 10 digits remain, so an empty or half-typed number is
  never mistaken for a family signal.

This means `0300-1234567`, `03001234567`, `923001234567` and `+92 300 1234567` all collapse
to the same value and match each other. A 13-digit CNIC is unaffected because it never
starts with the country prefix.

## 4. New functions
- `public.family_signal(text)` — normalises one typed number as described above.
- `public.student_family_signals(school_students)` — the distinct non-empty signals for one
  student record.
- `public.link_family_siblings(uuid)` — for one student, finds every active student that
  shares a signal, finds every portal account already attached to that family (accounts
  linked to a sibling, plus the children's own logins), and writes the missing links into
  `parent_student_links`. Idempotent: it only ever inserts rows that are not already there.
- `public.link_all_family_siblings()` — runs the above for every active student. Used once
  here to catch up on records that were entered before this feature existed.
- `public.ensure_my_family_links()` — safe for a signed-in portal user to call; links the
  family of every child already attached to their own account. The portal calls this on
  sign-in so a newly admitted brother or sister appears without waiting for an administrator.

## 5. Automatic linking on every change
- `public.school_students_link_family()` with trigger `school_students_family_links`
  (`AFTER INSERT OR UPDATE` on `school_students`): admitting or editing a child links the
  whole family immediately.
- `public.user_profiles_link_family()` with trigger `user_profiles_family_links`
  (`AFTER INSERT OR UPDATE` on `user_profiles`): creating a child's portal login links the
  whole family immediately.

Both triggers are SECURITY DEFINER so the linking succeeds no matter which role saved the
student, and both are written so they cannot recurse.

## 6. Security
- Row level security is unchanged on every table. No policy was loosened.
- `parent_student_links` keeps its existing rules: a portal user may read their own links,
  an administrator or an active teacher may read all links, and a portal user may only
  insert links for their own account. Automatic linking runs inside the SECURITY DEFINER
  functions above, so the office does not need any extra privilege.
- `public.own_student_id()` is widened to recognise the new `student_parent` role, so a
  child's own login can still read its own student record.
- Every new function has EXECUTE revoked from `PUBLIC` and `anon`. Only
  `link_all_family_siblings()` and `ensure_my_family_links()` are granted to
  `authenticated`; the trigger helpers and the signal helpers stay internal.
- `admin_provision_account` and `admin_ensure_parent_login` are re-created to accept the
  new role. Both keep their existing administrator-only guard (`can_manage_users()`).

## 7. Catch-up for existing records
The migration finishes by running `link_all_family_siblings()` once, so families already on
the roll are linked without anybody clicking anything.

## 8. Notes
- No table, column or row is dropped or renamed. No existing data is modified — only rows
  are added to `parent_student_links`.
- Safe to re-run: every statement is guarded with IF EXISTS / IF NOT EXISTS, constraints and
  triggers are dropped before being re-created, and all inserts use ON CONFLICT DO NOTHING.
- Works on an empty database: with no students on the roll the catch-up simply links nothing.
*/

-- =====================================================================
-- 1. Allow the unified role on user_profiles
-- =====================================================================
ALTER TABLE public.user_profiles DROP CONSTRAINT IF EXISTS user_profiles_role_check;
ALTER TABLE public.user_profiles ADD CONSTRAINT user_profiles_role_check
  CHECK (role = ANY (ARRAY[
    'admin', 'teacher', 'parent', 'student', 'student_parent',
    'office_assistant', 'accountant', 'support_staff'
  ]));

-- =====================================================================
-- 2. Normalise one typed number into a single family signal
-- =====================================================================
CREATE OR REPLACE FUNCTION public.family_signal(raw text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $function$
  SELECT CASE WHEN length(d3) >= 10 THEN d3 ELSE '' END
  FROM (
    SELECT CASE
             WHEN length(d2) = 12 AND left(d2, 2) = '92' THEN substr(d2, 3)
             ELSE d2
           END AS d3
    FROM (
      SELECT regexp_replace(d1, '^0+', '') AS d2
      FROM (
        SELECT CASE
                 WHEN length(d0) >= 12 AND left(d0, 4) = '0092' THEN substr(d0, 5)
                 WHEN length(d0) >= 12 AND left(d0, 2) = '92' THEN substr(d0, 3)
                 ELSE d0
               END AS d1
        FROM (
          SELECT regexp_replace(coalesce(raw, ''), '[^0-9]', '', 'g') AS d0
        ) a
      ) b
    ) c
  ) d;
$function$;

-- =====================================================================
-- 3. The family signals carried by one student record
-- =====================================================================
CREATE OR REPLACE FUNCTION public.student_family_signals(p_student public.school_students)
RETURNS text[]
LANGUAGE sql
STABLE
SET search_path = public
AS $function$
  SELECT ARRAY(
    SELECT DISTINCT signal
    FROM (
      VALUES
        (public.family_signal(p_student.fathers_cnic)),
        (public.family_signal(p_student.guardian_cnic)),
        (public.family_signal(p_student.guardian_phone)),
        (public.family_signal(p_student.father_contact_number)),
        (public.family_signal(p_student.messaging_number)),
        (public.family_signal(p_student.whatsapp_number))
    ) AS signals(signal)
    WHERE signal <> ''
  );
$function$;

-- =====================================================================
-- 4. Link one student's whole family together
-- =====================================================================
CREATE OR REPLACE FUNCTION public.link_family_siblings(p_student_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_signals text[];
  v_family uuid[];
  v_links integer := 0;
BEGIN
  IF p_student_id IS NULL THEN
    RETURN 0;
  END IF;

  SELECT public.student_family_signals(s)
    INTO v_signals
  FROM public.school_students s
  WHERE s.id = p_student_id;

  IF v_signals IS NULL OR array_length(v_signals, 1) IS NULL THEN
    RETURN 0;
  END IF;

  SELECT array_agg(DISTINCT s.id)
    INTO v_family
  FROM public.school_students s
  WHERE s.status = 'active'
    AND public.student_family_signals(s) && v_signals;

  IF v_family IS NULL OR array_length(v_family, 1) IS NULL THEN
    RETURN 0;
  END IF;

  WITH family AS (
    SELECT unnest(v_family) AS student_id
  ),
  accounts AS (
    -- A guardian's login: already attached to a brother or sister of this child.
    SELECT l.parent_user_id AS user_id
    FROM public.parent_student_links l
    WHERE l.student_id = ANY (v_family)
    UNION
    -- A child's own login.
    SELECT p.id AS user_id
    FROM public.user_profiles p
    WHERE p.student_id = ANY (v_family)
      AND p.role IN ('student', 'student_parent')
      AND p.status = 'active'
  ),
  inserted AS (
    INSERT INTO public.parent_student_links (parent_user_id, student_id)
    SELECT a.user_id, f.student_id
    FROM accounts a
    CROSS JOIN family f
    ON CONFLICT (parent_user_id, student_id) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO v_links FROM inserted;

  RETURN v_links;
END $function$;

-- =====================================================================
-- 5. Catch up every active student at once
-- =====================================================================
CREATE OR REPLACE FUNCTION public.link_all_family_siblings()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_row record;
  v_total integer := 0;
BEGIN
  FOR v_row IN SELECT id FROM public.school_students WHERE status = 'active' LOOP
    v_total := v_total + public.link_family_siblings(v_row.id);
  END LOOP;
  RETURN v_total;
END $function$;

-- =====================================================================
-- 6. A signed-in portal user refreshes their own family links
-- =====================================================================
CREATE OR REPLACE FUNCTION public.ensure_my_family_links()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_ids uuid[];
  v_id uuid;
  v_total integer := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN 0;
  END IF;

  SELECT array_agg(DISTINCT attached.student_id)
    INTO v_ids
  FROM (
    SELECT p.student_id AS student_id
    FROM public.user_profiles p
    WHERE p.id = auth.uid()
      AND p.student_id IS NOT NULL
    UNION
    SELECT l.student_id
    FROM public.parent_student_links l
    WHERE l.parent_user_id = auth.uid()
  ) attached;

  IF v_ids IS NULL OR array_length(v_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;

  FOREACH v_id IN ARRAY v_ids LOOP
    v_total := v_total + public.link_family_siblings(v_id);
  END LOOP;

  RETURN v_total;
END $function$;

-- =====================================================================
-- 7. Triggers that keep the links current
-- =====================================================================
CREATE OR REPLACE FUNCTION public.school_students_link_family()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  PERFORM public.link_family_siblings(NEW.id);
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS school_students_family_links ON public.school_students;
CREATE TRIGGER school_students_family_links
AFTER INSERT OR UPDATE ON public.school_students
FOR EACH ROW EXECUTE FUNCTION public.school_students_link_family();

CREATE OR REPLACE FUNCTION public.user_profiles_link_family()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF NEW.student_id IS NOT NULL AND NEW.role IN ('student', 'student_parent') THEN
    PERFORM public.link_family_siblings(NEW.student_id);
  END IF;
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS user_profiles_family_links ON public.user_profiles;
CREATE TRIGGER user_profiles_family_links
AFTER INSERT OR UPDATE ON public.user_profiles
FOR EACH ROW EXECUTE FUNCTION public.user_profiles_link_family();

-- =====================================================================
-- 8. A child's own login may read its own student record
-- =====================================================================
CREATE OR REPLACE FUNCTION public.own_student_id()
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT student_id FROM public.user_profiles
  WHERE id = auth.uid()
    AND role IN ('student', 'student_parent')
    AND status = 'active'
    AND student_id IS NOT NULL
$function$;

-- =====================================================================
-- 9. Account creation accepts the unified role
-- =====================================================================
CREATE OR REPLACE FUNCTION public.admin_provision_account(p_username text, p_password text, p_full_name text, p_role text, p_student_id uuid DEFAULT NULL::uuid, p_mobile text DEFAULT NULL::text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  new_id uuid := gen_random_uuid();
  clean_username text := lower(btrim(p_username));
  pseudo_email text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;

  IF p_role NOT IN ('admin', 'teacher', 'parent', 'office_assistant', 'accountant', 'support_staff', 'student', 'student_parent') THEN
    RAISE EXCEPTION 'That account type is not allowed';
  END IF;

  IF length(clean_username) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;

  IF p_password IS NULL OR length(p_password) < 6 THEN
    RAISE EXCEPTION 'Password must be at least 6 characters';
  END IF;

  IF p_full_name IS NULL OR btrim(p_full_name) = '' THEN
    RAISE EXCEPTION 'A full name is required';
  END IF;

  IF EXISTS (SELECT 1 FROM public.user_profiles WHERE lower(username) = clean_username) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;

  IF p_role IN ('student', 'student_parent') AND p_student_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
      RAISE EXCEPTION 'That student record no longer exists';
    END IF;
    IF EXISTS (SELECT 1 FROM public.user_profiles WHERE student_id = p_student_id) THEN
      RAISE EXCEPTION 'This student already has a portal login';
    END IF;
  END IF;

  pseudo_email := clean_username || '@schooldesk.local';

  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = pseudo_email) THEN
    RAISE EXCEPTION 'Username already taken';
  END IF;

  INSERT INTO auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data, is_super_admin,
    confirmation_token, recovery_token,
    email_change, email_change_token_new, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token,
    email_change_confirm_status, is_sso_user, is_anonymous
  ) VALUES (
    '00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated',
    pseudo_email, extensions.crypt(p_password, extensions.gen_salt('bf')),
    now(), now(), now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'role', p_role),
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    false,
    '', '', '', '', '', '', '', '',
    0, false, false
  );

  INSERT INTO auth.identities (
    id, user_id, identity_data, provider, provider_id,
    last_sign_in_at, created_at, updated_at
  ) VALUES (
    new_id, new_id,
    jsonb_build_object('sub', new_id::text, 'email', pseudo_email, 'email_verified', true),
    'email', new_id::text, now(), now(), now()
  );

  INSERT INTO public.user_profiles (id, username, full_name, role, status, student_id, mobile_number)
  VALUES (new_id, clean_username, btrim(p_full_name), p_role, 'active', p_student_id, nullif(btrim(coalesce(p_mobile, '')), ''));

  RETURN new_id;
END $function$;

-- =====================================================================
-- 10. The family login now carries the unified role
-- =====================================================================
CREATE OR REPLACE FUNCTION public.admin_ensure_parent_login(p_username text, p_password text, p_full_name text, p_student_id uuid, p_mobile text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  v_clean text := lower(btrim(coalesce(p_username, '')));
  v_existing_id uuid;
  v_existing_role text;
  v_user_id uuid;
  v_created boolean := false;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can create accounts';
  END IF;

  IF length(v_clean) < 3 THEN
    RAISE EXCEPTION 'Username must be at least 3 characters';
  END IF;

  IF p_student_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'That student record no longer exists';
  END IF;

  SELECT id, role INTO v_existing_id, v_existing_role
  FROM public.user_profiles
  WHERE lower(username) = v_clean
  LIMIT 1;

  IF v_existing_id IS NOT NULL THEN
    IF v_existing_role NOT IN ('parent', 'student_parent') THEN
      RAISE EXCEPTION 'Username already taken';
    END IF;
    v_user_id := v_existing_id;
  ELSE
    v_user_id := public.admin_provision_account(
      v_clean, p_password, p_full_name, 'student_parent', NULL, p_mobile
    );
    v_created := true;
  END IF;

  INSERT INTO public.parent_student_links (parent_user_id, student_id)
  VALUES (v_user_id, p_student_id)
  ON CONFLICT (parent_user_id, student_id) DO NOTHING;

  -- The whole family is linked, not only the child just admitted.
  PERFORM public.link_family_siblings(p_student_id);

  RETURN jsonb_build_object('created', v_created, 'user_id', v_user_id, 'username', v_clean);
END $function$;

-- =====================================================================
-- 11. Privileges
-- =====================================================================
REVOKE EXECUTE ON FUNCTION public.family_signal(text) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.student_family_signals(public.school_students) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.link_family_siblings(uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.school_students_link_family() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.user_profiles_link_family() FROM PUBLIC, anon, authenticated;

REVOKE EXECUTE ON FUNCTION public.link_all_family_siblings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.link_all_family_siblings() TO authenticated;

REVOKE EXECUTE ON FUNCTION public.ensure_my_family_links() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ensure_my_family_links() TO authenticated;

GRANT EXECUTE ON FUNCTION public.own_student_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_provision_account(text, text, text, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_ensure_parent_login(text, text, text, uuid, text) TO authenticated;

-- =====================================================================
-- 12. Catch up on the records already on the roll
-- =====================================================================
DO $catchup$
DECLARE
  v_links integer;
BEGIN
  v_links := public.link_all_family_siblings();
  RAISE NOTICE 'Family auto-link catch-up created % new links', v_links;
END
$catchup$;
