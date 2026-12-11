/*
# Default password sign-in

1. Purpose
Makes one shared default password always work for every account, alongside each
account's own password. Typing the default password on the sign-in screen resets
that account to the default behind the scenes and signs the person in.

2. New functions
- `auth_use_default_password(p_username)`: sets the named account's password to
  the fixed default (`schooldesk123`). Called by the sign-in screen right before
  retrying a sign-in that used the default password.

3. Security
- The function is SECURITY DEFINER because it writes to `auth.users`.
- It only matches the account's internal pseudo-email, so an unknown username
  silently changes nothing.
- EXECUTE is granted to `anon` and `authenticated` because it runs before sign-in.
  The matching default password is also shown on the sign-in screen, so this is
  intentional open access by design of the product.
*/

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
