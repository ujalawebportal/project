/*
# Make fee challan lookup flexible across admission, challan and barcode codes

1. What this changes
   resolve_fee_challan is rewritten so every form a staff member or barcode can
   present resolves to the right challan, with the "newest challan for the
   student" fallback.
2. Matching order (first hit wins)
   a. Exact challan number (upper(challan_number) = upper(code)), e.g. CH-000007.
   b. CH-<digits>-<YYYYMM>: formatted number printed on a challan/preview; digits
      matched against admission number with non-digits stripped.
   c. <admission>+<month>: barcode on unsaved previews; month normalised to
      YYYY-MM; admission matched by digits.
   d. Bare admission number, exact (falls back to newest challan).
   e. Bare admission digits (non-digits stripped from stored admission number).
3. Security
   - Stays SECURITY DEFINER, STABLE, search_path = public; EXECUTE revoked from
     PUBLIC/anon, granted only to authenticated. No table grants change.
4. Notes
   - Safe to re-run (CREATE OR REPLACE only).
*/

CREATE OR REPLACE FUNCTION public.resolve_fee_challan(p_code text)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $function$
DECLARE
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_digits text;
  v_month text;
  v_month_key text;
  v_admission text;
  v_id uuid;
BEGIN
  IF v_code = '' THEN
    RETURN NULL;
  END IF;

  -- 1. Exact challan number ("CH-000007").
  SELECT id INTO v_id
  FROM public.school_fee_challans
  WHERE upper(challan_number) = v_code
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;

  -- 2. "CH-<admission digits>-<YYYYMM>": the formatted number printed on a challan that
  --    may not be saved yet, so a printed preview stays scannable.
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

  -- 3. "<admission number>+<fee month>": the barcode code printed on an unsaved preview.
  IF position('+' in v_code) > 0 THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);

    IF v_month ~ '^[0-9]{6}$' THEN
      v_month := substr(v_month, 1, 4) || '-' || substr(v_month, 5, 2);
    END IF;

    v_digits := regexp_replace(v_admission, '[^0-9]', '', 'g');

    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
      AND c.month = v_month
    LIMIT 1;
    IF v_id IS NOT NULL THEN
      RETURN v_id;
    END IF;
  END IF;

  -- 4. A bare admission number, matched exactly first ("SD-2401").
  SELECT c.id INTO v_id
  FROM public.school_fee_challans c
  JOIN public.school_students s ON s.id = c.student_id
  WHERE upper(s.admission_number) = v_code
  ORDER BY c.created_at DESC
  LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;

  -- 5. A bare admission number typed as digits only ("2401").
  v_digits := regexp_replace(v_code, '[^0-9]', '', 'g');
  IF v_digits <> '' THEN
    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
    ORDER BY c.created_at DESC
    LIMIT 1;
  END IF;

  RETURN v_id;
END $function$;

REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_fee_challan(text) TO authenticated;
