CREATE OR REPLACE FUNCTION public.resolve_fee_challan(p_code text)
RETURNS uuid
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_admission text;
  v_month text;
  v_id uuid;
  v_digits text;
  v_month_key text;
BEGIN
  IF v_code = '' THEN
    RETURN NULL;
  END IF;

  SELECT id INTO v_id
  FROM public.school_fee_challans
  WHERE upper(challan_number) = v_code
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;

  -- "CH-<admission digits>-<YYYYMM>": the formatted number printed on a challan that
  -- may not be saved yet, so a printed preview stays scannable.
  IF v_code ~ '^CH-[0-9]+-[0-9]{6}$' THEN
    v_digits := split_part(v_code, '-', 2);
    v_month_key := split_part(v_code, '-', 3);
    v_month := substr(v_month_key, 1, 4) || '-' || substr(v_month_key, 5, 2);

    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
      AND c.month = v_month
    ORDER BY c.created_at DESC
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;

  -- "<admission number>+<fee month>": the code printed on a challan that has not
  -- been saved yet, so staff can still scan it straight off the preview.
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE upper(s.admission_number) = v_admission
      AND c.month = v_month
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;

  -- A bare admission number resolves to that student's newest challan.
  SELECT c.id INTO v_id
  FROM public.school_fee_challans c
  JOIN public.school_students s ON s.id = c.student_id
  WHERE upper(s.admission_number) = v_code
  ORDER BY c.created_at DESC
  LIMIT 1;

  RETURN v_id;
END $$;

REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon, authenticated;