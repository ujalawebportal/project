/*
# Revoke anon grants on admin_broadcast_messages

The initial migration granted only to authenticated, but the anon role
inherited INSERT/UPDATE/DELETE grants. Since all policies are TO authenticated
only, anon can't actually use them, but we revoke to be clean.
*/

REVOKE INSERT, UPDATE, DELETE ON admin_broadcast_messages FROM anon;
