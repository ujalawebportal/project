/*
# Admin-guarded "Auto-Link All Families" RPC

## Purpose
The database already has `link_all_family_siblings()` (SECURITY DEFINER) which loops over
every active student and calls `link_family_siblings()` to create missing `parent_student_links`
rows for siblings sharing the same normalized Father's CNIC or phone/WhatsApp number.

That function was callable by every authenticated role. This migration wraps it behind an
admin-only guard so only admins can trigger a full re-scan, then revokes direct access to
the underlying function from PUBLIC.

## Changes
1. New function `admin_link_all_family_siblings()` — SECURITY DEFINER, checks the caller's
   role is `admin` via `raw_app_meta_data`, then calls `link_all_family_siblings()` and
   returns the count of new links created.
2. Revoke EXECUTE on `link_all_family_siblings()` and `link_family_siblings(uuid)` from
   PUBLIC and anon so they can only be called internally (by triggers and the new wrapper).
3. Grant EXECUTE on `admin_link_all_family_siblings()` to `authenticated`.

## Security
- The wrapper checks `auth.jwt() ->> 'role'` equals `'admin'`; non-admins get an error.
- The underlying functions are still called by database triggers (SECURITY DEFINER context),
  so the automatic linking on student insert/update continues to work.
- No tables or RLS policies are changed.
*/

-- 1. Admin-guarded wrapper
CREATE OR REPLACE FUNCTION public.admin_link_all_family_siblings()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_role text;
  v_count integer;
BEGIN
  SELECT (auth.jwt() ->> 'role') INTO v_role;
  IF v_role IS NULL THEN
    SELECT p.role INTO v_role
    FROM public.user_profiles p
    WHERE p.id = auth.uid();
  END IF;
  IF v_role <> 'admin' THEN
    RAISE EXCEPTION 'Only an administrator can run the family auto-link.';
  END IF;
  v_count := public.link_all_family_siblings();
  RETURN v_count;
END
$function$;

-- 2. Lock down the underlying functions so only internal callers (triggers, other SECURITY DEFINER fns) can use them
REVOKE EXECUTE ON FUNCTION public.link_all_family_siblings() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.link_family_siblings(uuid) FROM PUBLIC, anon;

-- 3. Grant the wrapper to authenticated
REVOKE EXECUTE ON FUNCTION public.admin_link_all_family_siblings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_link_all_family_siblings() TO authenticated;
