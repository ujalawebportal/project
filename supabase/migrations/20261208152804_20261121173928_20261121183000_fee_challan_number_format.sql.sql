CREATE OR REPLACE FUNCTION public.fee_challan_number_for(p_student_id uuid, p_month text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_admission text;
  v_month text;
  v_base text;
  v_existing text;
  v_candidate text;
  v_suffix integer := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.school_students WHERE id = p_student_id) THEN
    RAISE EXCEPTION 'That student no longer exists';
  END IF;

  SELECT regexp_replace(coalesce(admission_number, ''), '[^0-9]', '', 'g')
    INTO v_admission
    FROM public.school_students
   WHERE id = p_student_id;

  IF coalesce(v_admission, '') = '' THEN
    RAISE EXCEPTION 'That student has no admission number, so a challan number cannot be built';
  END IF;

  v_month := nullif(btrim(coalesce(p_month, '')), '');
  IF v_month IS NULL THEN
    v_month := to_char(CURRENT_DATE, 'YYYY-MM');
  END IF;
  IF v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RAISE EXCEPTION 'That fee month is not valid';
  END IF;

  v_base := 'CH-' || v_admission || '-' || replace(v_month, '-', '');

  -- A challan already issued for this student and month keeps the number it was
  -- printed with.
  SELECT challan_number
    INTO v_existing
    FROM public.school_fee_challans
   WHERE student_id = p_student_id
     AND month = v_month
   LIMIT 1;

  IF coalesce(btrim(v_existing), '') <> '' THEN
    RETURN v_existing;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext(v_base));

  v_candidate := v_base;
  WHILE EXISTS (
    SELECT 1 FROM public.school_fee_challans WHERE upper(challan_number) = v_candidate
  ) LOOP
    v_suffix := v_suffix + 1;
    v_candidate := v_base || '-' || lpad(v_suffix::text, 2, '0');
  END LOOP;

  RETURN v_candidate;
END $$;

REVOKE EXECUTE ON FUNCTION public.fee_challan_number_for(uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.next_fee_challan_number(p_student_id uuid, p_month text DEFAULT NULL)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  RETURN public.fee_challan_number_for(p_student_id, p_month);
END $$;

REVOKE EXECUTE ON FUNCTION public.next_fee_challan_number(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.next_fee_challan_number(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.assign_fee_challan_number()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.challan_number IS NULL OR btrim(NEW.challan_number) = '' THEN
    NEW.challan_number := public.fee_challan_number_for(NEW.student_id, NEW.month);
  END IF;
  RETURN NEW;
END $$;

DROP SEQUENCE IF EXISTS public.school_fee_challan_number_seq;