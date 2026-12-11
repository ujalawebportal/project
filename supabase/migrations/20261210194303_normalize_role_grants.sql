-- Normalize table grants: the anon role could write (even TRUNCATE) on many tables
-- while lacking SELECT on most, which broke logged-out screens. RLS remains the
-- gatekeeper for every row, so anon gets read-only access and nothing else.
GRANT USAGE ON SCHEMA public TO anon, authenticated;

DO $$
DECLARE
  tbl record;
BEGIN
  FOR tbl IN
    SELECT table_name FROM information_schema.tables
    WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
  LOOP
    -- Anonymous visitors: read-only, everywhere.
    EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.%I FROM anon', tbl.table_name);
    EXECUTE format('GRANT SELECT ON public.%I TO anon', tbl.table_name);
    -- Signed-in users already hold their grants from the migrations; guarantee SELECT.
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', tbl.table_name);
    -- The server-side role keeps full access.
    EXECUTE format('GRANT ALL ON public.%I TO service_role', tbl.table_name);
  END LOOP;
END $$;