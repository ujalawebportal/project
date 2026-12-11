/*
# Resolve a formatted challan code (CH-<admission digits>-<YYYYMM>)

1. What this changes
   `public.resolve_fee_challan(p_code text)` gains one extra lookup path so the
   formatted challan number printed on a challan preview (before the challan row
   exists) can still be scanned and resolved.
2. Lookup order
   a. exact challan number match (unchanged, wins first);
   b. CH-<admission digits>-<YYYYMM> (new): student found by comparing the digits
      of their admission number, month read from the code;
   c. "<admission number>+<fee month>" (unchanged);
   d. bare admission number (unchanged).
3. Security
   - No change to privileges: stays SECURITY DEFINER with EXECUTE revoked from
     PUBLIC, anon and authenticated (internal helper called by lookup_fee_challan
     and record_fee_payment, which do their own is_staff() check).
   - No table, column, policy or grant is touched.
4. Notes
   - Old sequence-style numbers (CH-000001) keep resolving through the
     exact-match branch, so nothing already printed breaks.
   - Idempotent: the function is CREATE OR REPLACE.
*/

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
  IF v_id IS NOT NULL
  THEN
    RETURN v_id;
  END IF;

  IF v_code ~ '^CH-[0-9]+-[0-9]{6}$' THEN
    v_digits := split_part(split_part(v_code, '-', 2), '-', 1);
    v_month_key := substr(split_part(v_code, '-', 3), 1, 4) || '-' || substr(split_part(v_code, '-', 3), 5, 2);

    SELECT s.id INTO v_id
    FROM public.school_students s
    WHERE regexp_replace(coalesce(s.admission_number, ''), '[^0-9]', '', 'g') = v_digits
    LIMIT 1;

    IF v_id IS NOT NULL THEN
      RETURN (
        SELECT c.id
        FROM public.school_fee_challans c
        WHERE c.student_id = v_id
          AND c.month = v_month_key
        ORDER BY c.created_at DESC
        LIMIT 1
      );
    END IF;
    RETURN NULL;
  END IF;

  IF v_code LIKE '%+%' THEN
    v_admission := split_part(v_code, '+', 1);
    v_month := split_part(v_code, '+', 2);

    SELECT c.id INTO v_id
    FROM public.school_fee_challans c
    JOIN public.school_students s ON s.id = c.student_id
    WHERE upper(s.admission_number) = upper(v_admission)
      AND c.month = v_month
    ORDER BY c.created_at DESC
    LIMIT 1;
    RETURN v_id;
  END IF;

  SELECT s.id INTO v_id
  FROM public.school_students s
  WHERE upper(s.admission_number) = v_code
  LIMIT 1;

  IF v_id IS NULL THEN
    RETURN NULL;
  END IF;

  RETURN (
    SELECT c.id
    FROM public.school_fee_challans c
    WHERE c.student_id = v_id
    ORDER BY c.created_at DESC
    LIMIT 1
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.resolve_fee_challan(text) FROM PUBLIC, anon, authenticated;
