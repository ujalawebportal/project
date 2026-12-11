/*
# Force password change on next login

1. New Columns
- `user_profiles.force_password_change` (boolean, NOT NULL, default false)
  When an admin resets a password and checks "Force password change on next login",
  this flag is set to true. The frontend reads it after sign-in and shows a
  non-closable password-change modal. The user's own password update clears it.

2. Modified Functions
- `admin_set_password(p_user_id, p_password, p_force_change boolean DEFAULT false)`
  Accepts an optional third parameter. When true (or omitted-and-explicitly-true),
  sets `force_password_change = true` on the target user_profiles row. When false,
  sets it to false so a plain reset does not leave a stale flag.
- New `clear_force_password_change()` — SECURITY DEFINER, callable by authenticated.
  Lets the currently signed-in user clear their own flag after changing password.

3. Security
- `admin_set_password` already requires `can_manage_users()` (admin-only) and is
  SECURITY DEFINER. The new parameter does not change access control.
- `clear_force_password_change` is SECURITY DEFINER and only touches the caller's
  own row (`WHERE id = auth.uid()`). EXECUTE revoked from PUBLIC/anon, granted to
  authenticated.
- No new RLS policies needed: `user_profiles` already has owner-scoped SELECT/UPDATE.
- GRANT UPDATE on the new column is covered by the existing table-level UPDATE grant.
*/

ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS force_password_change boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.admin_set_password(
  p_user_id uuid,
  p_password text,
  p_force_change boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth', 'extensions'
AS $function$
DECLARE
  target_role text;
BEGIN
  IF NOT public.can_manage_users() THEN
    RAISE EXCEPTION 'Only administrators can reset passwords';
  END IF;

  IF p_password IS NULL OR length(p_password) < 6 THEN
    RAISE EXCEPTION 'Password must be at least 6 characters';
  END IF;

  SELECT role INTO target_role FROM public.user_profiles WHERE id = p_user_id;
  IF target_role IS NULL THEN
    RAISE EXCEPTION 'That account no longer exists';
  END IF;

  IF target_role = 'admin' AND p_user_id <> auth.uid() THEN
    RAISE EXCEPTION 'An administrator password can only be changed by that administrator';
  END IF;

  UPDATE auth.users
  SET encrypted_password = extensions.crypt(p_password, extensions.gen_salt('bf')),
      updated_at = now()
  WHERE id = p_user_id;

  UPDATE public.user_profiles
  SET force_password_change = p_force_change
  WHERE id = p_user_id;
END $function$;

CREATE OR REPLACE FUNCTION public.clear_force_password_change()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE public.user_profiles
  SET force_password_change = false
  WHERE id = auth.uid();
END $function$;

REVOKE EXECUTE ON FUNCTION public.clear_force_password_change() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clear_force_password_change() TO authenticated;
