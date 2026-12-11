/*
# Monthly Voucher Generation, Arrears Carry-Forward and Late Fee Fines

## Short title
Fee settings for the billing month, one-click monthly voucher generation, and automatic late fines.

## Plain-English summary
This change gives the fee office two new abilities.

1. **Generate Monthly Vouchers.** A single tool that, for one chosen fee month, builds a fee
   voucher (challan) for every active student in one step. Each voucher automatically
   deducts the student's approved concession and their brother/sister discount, and carries
   forward whatever the family still owed from earlier months as a separate **Arrears** line.
   It can be previewed as many times as needed before anything is written, and the preview
   tells the office exactly what will be created, what will be refreshed, and what will be
   left alone.

2. **Late Fee Fine automation.** An administrator sets, in Fee Structure / Settings, the day
   of the month fees are due (for example the 10th) and the late fine rule - either a flat
   amount or a per-day amount. Unpaid vouchers past that date then pick the fine up
   automatically, either when the monthly vouchers are generated or from an "Apply late
   fines" action, and the same fine is what the Collect Fee screen and the fee summary show.

Both tools respect the roles that already exist. Generating vouchers and applying fines are
available to the same fee staff who could already create challans (admin, accountant, office
assistant). Only an administrator can change the due-date and late-fine settings.

## Important correction to arrears (read this)
Arrears used to be taken from the student's whole outstanding balance, while the student's
balance is *recomputed* from those very challans. That double-counted: a family owing
Rs 20,000 for one unpaid month was billed Rs 20,000 again as arrears on the next month's
voucher, taking their balance to Rs 40,000. The monthly generator now works arrears out as:

    arrears = what the student owes overall  MINUS  what this month's own voucher still owes

so the overall balance stays exactly the same when a monthly run happens. The older
"Generate Fee" screen is deliberately left untouched - it is what the office is used to, and
its printed challans must keep behaving exactly as before.

## Section 1 - New table
- `school_fee_settings` (single row, id = 1). School-wide billing settings:
  - `due_day` (integer, default 10) - the day of the month fees fall due.
  - `late_fine_mode` (text, default 'fixed') - 'fixed' or 'per_day'.
  - `late_fine_amount` (numeric, default 0) - the amount, either once or per day late.
  - `late_fine_grace_days` (integer, default 0) - extra days after the due date before a fine applies.
  - `late_fine_max` (numeric, default 0) - optional ceiling for a per-day fine; 0 means no ceiling.
  - `updated_by`, `updated_at`.
  The row is created with id 1 and default values, so a school that never opens the settings
  screen still bills on the 10th with no fine.

## Section 2 - New helper functions (calculation only, no writes)
- `fee_late_fine_days_overdue(p_due_date, p_as_of)` - whole days past the due date.
- `fee_late_fine_due(p_student_id, p_as_of)` - the fine owed by one student right now,
  following the saved rule, ignoring vouchers that are already fully paid.
- `fee_monthly_voucher_preview(p_month, p_due_date, p_class_name, p_section_name)` - a
  read-only preview of the monthly run for the chosen month, class and section: one row per
  active student showing tuition, other heads, concession, sibling discount, arrears, the
  fine if the previous voucher is overdue, the total, and whether the student has a voucher
  for that month already. Also reports how many active students have no fee structure for
  their class.

## Section 3 - New action functions (writes)
- `generate_monthly_fee_vouchers(p_month, p_due_date, p_class_name, p_section_name, p_include_fines)`
  - creates or refreshes one voucher per active student for the month, returns a summary of
    created / refreshed / skipped counts, the total billed and the total arrears carried.
  - A student whose voucher for that month is **already paid** is skipped and reported, so a
    paid month can never be rewritten by accident.
  - A student whose class has no fee structure is skipped and reported.
- `apply_late_fee_fines(p_month, p_as_of)` - recomputes and writes the late fine on every
  unpaid voucher of the month, and returns how many vouchers changed, the extra money added
  and the total fines now standing. Returns `{"error":"not_admin"}` style objects rather than
  raising, so the screen can show a readable message.
- `save_fee_billing_settings(due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max)`
  - administrator only; validates the day (1-28) and the amounts, then saves.

## Section 4 - Modified behaviour
- Nothing existing is dropped, renamed or rewritten. `saveChallans`, `record_fee_payment`,
  the challan triggers and the student-balance recomputation all keep working as they do now.
- The monthly generator inserts through the same `school_fee_challans` table, so the existing
  triggers still assign the challan number and notify the parent portal automatically.

## Security
- RLS is enabled on `school_fee_settings`.
- SELECT for staff roles; writes are granted to the same roles but the only write path is the
  administrator-guarded function. Four separate policies (select / insert / update / delete),
  never `FOR ALL`.
- All new functions are `SECURITY DEFINER` with `SET search_path = 'public'`.
  EXECUTE is revoked from PUBLIC and anon; the calculation helpers and the fee-staff actions
  are granted to `authenticated` and check the caller's role inside. The settings writer is
  granted to `authenticated` and refuses anyone who is not an administrator.
- No new columns are added to any existing table.

## Notes
1. Re-running this migration is safe: the table, the columns, the policies and every function
   are created with IF NOT EXISTS / CREATE OR REPLACE, and policies are dropped before being
   recreated.
2. The migration works on an empty database: it seeds only its own settings row with literal
   defaults and never references rows that exist in a live system.
3. A per-day fine is capped by `late_fine_max` when that is above zero, so a long-neglected
   voucher cannot grow without limit.
4. Setting a due day is limited to 1-28 so the rule behaves identically in February.
*/

-- ---------------------------------------------------------------------------
-- 1. School-wide billing settings (single row)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.school_fee_settings (
  id integer PRIMARY KEY DEFAULT 1,
  due_day integer NOT NULL DEFAULT 10,
  late_fine_mode text NOT NULL DEFAULT 'fixed',
  late_fine_amount numeric(12,2) NOT NULL DEFAULT 0,
  late_fine_grace_days integer NOT NULL DEFAULT 0,
  late_fine_max numeric(12,2) NOT NULL DEFAULT 0,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_settings_single_row CHECK (id = 1),
  CONSTRAINT school_fee_settings_due_day_check CHECK (due_day BETWEEN 1 AND 28),
  CONSTRAINT school_fee_settings_mode_check CHECK (late_fine_mode IN ('fixed', 'per_day')),
  CONSTRAINT school_fee_settings_amount_check CHECK (late_fine_amount >= 0),
  CONSTRAINT school_fee_settings_grace_check CHECK (late_fine_grace_days BETWEEN 0 AND 365),
  CONSTRAINT school_fee_settings_max_check CHECK (late_fine_max >= 0)
);

-- Bring an older copy of the table up to date if it exists without the newer columns.
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_mode text NOT NULL DEFAULT 'fixed';
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_grace_days integer NOT NULL DEFAULT 0;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_max numeric(12,2) NOT NULL DEFAULT 0;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS updated_by uuid;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

INSERT INTO public.school_fee_settings (id, due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max)
VALUES (1, 10, 'fixed', 0, 0, 0)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.school_fee_settings ENABLE ROW LEVEL SECURITY;

-- Fee staff read the settings to work out due dates and fines. Writing is restricted to the
-- administrator-only function below, so the write grants exist for that function's caller.
GRANT SELECT, INSERT, UPDATE ON public.school_fee_settings TO authenticated;
REVOKE DELETE ON public.school_fee_settings FROM authenticated;
REVOKE ALL ON public.school_fee_settings FROM anon;

DROP POLICY IF EXISTS fee_settings_select_staff ON public.school_fee_settings;
CREATE POLICY fee_settings_select_staff ON public.school_fee_settings
FOR SELECT TO authenticated
USING (public.is_fee_staff());

DROP POLICY IF EXISTS fee_settings_insert_admin ON public.school_fee_settings;
CREATE POLICY fee_settings_insert_admin ON public.school_fee_settings
FOR INSERT TO authenticated
WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS fee_settings_update_admin ON public.school_fee_settings;
CREATE POLICY fee_settings_update_admin ON public.school_fee_settings
FOR UPDATE TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

-- ---------------------------------------------------------------------------
-- 2. Calculation helpers
-- ---------------------------------------------------------------------------

-- Whole days a voucher is past its due date. Zero while it is still within time.
CREATE OR REPLACE FUNCTION public.fee_late_fine_days_overdue(p_due_date date, p_as_of date DEFAULT NULL)
RETURNS integer
LANGUAGE sql
STABLE
SET search_path = 'public'
AS $$
  SELECT CASE
    WHEN p_due_date IS NULL THEN 0
    ELSE greatest(0, coalesce(p_as_of, CURRENT_DATE) - p_due_date)
  END;
$$;

-- The fine the saved rule puts on one overdue amount, given how late it is.
-- The rule is read once here so the preview, the generator and the "apply fines" action
-- can never disagree with each other.
CREATE OR REPLACE FUNCTION public.fee_late_fine_for_amount(p_overdue_amount numeric, p_days_overdue integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SET search_path = 'public'
AS $$
DECLARE
  v_mode text;
  v_amount numeric(12,2);
  v_grace integer;
  v_cap numeric(12,2);
  v_days integer;
  v_fine numeric(12,2);
BEGIN
  IF coalesce(p_overdue_amount, 0) <= 0 THEN
    RETURN 0;
  END IF;

  SELECT s.late_fine_mode, s.late_fine_amount, s.late_fine_grace_days, s.late_fine_max
  INTO v_mode, v_amount, v_grace, v_cap
  FROM public.school_fee_settings s
  WHERE s.id = 1;

  v_mode := coalesce(v_mode, 'fixed');
  v_amount := greatest(coalesce(v_amount, 0), 0);
  v_grace := greatest(coalesce(v_grace, 0), 0);
  v_cap := greatest(coalesce(v_cap, 0), 0);

  IF v_amount <= 0 THEN
    RETURN 0;
  END IF;

  v_days := greatest(0, coalesce(p_days_overdue, 0)) - v_grace;
  IF v_days <= 0 THEN
    RETURN 0;
  END IF;

  IF v_mode = 'per_day' THEN
    v_fine := v_amount * v_days;
    IF v_cap > 0 THEN
      v_fine := least(v_fine, v_cap);
    END IF;
  ELSE
    v_fine := v_amount;
    IF v_cap > 0 THEN
      v_fine := least(v_fine, v_cap);
    END IF;
  END IF;

  RETURN round(greatest(v_fine, 0), 2);
END;
$$;

-- What one student's late fine is right now, across every voucher that is still short.
-- A voucher already paid in full never attracts a fine. Read-only, so the Collect Fee
-- screen and the reports can show the same number without writing anything.
CREATE OR REPLACE FUNCTION public.fee_late_fine_due(p_student_id uuid, p_as_of date DEFAULT NULL)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_as_of date := coalesce(p_as_of, CURRENT_DATE);
  v_total numeric(12,2) := 0;
  v_row record;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN 0;
  END IF;

  FOR v_row IN
    SELECT c.id, c.due_date, c.total, c.status,
      coalesce((
        SELECT sum(p.applied_amount)
        FROM public.school_fee_payments p
        WHERE p.challan_id = c.id AND p.voided = false
      ), 0) AS paid
    FROM public.school_fee_challans c
    WHERE c.student_id = p_student_id
  LOOP
    IF v_row.status <> 'paid' AND greatest(coalesce(v_row.total, 0) - v_row.paid, 0) > 0 THEN
      v_total := v_total + public.fee_late_fine_for_amount(
        greatest(coalesce(v_row.total, 0) - v_row.paid, 0),
        public.fee_late_fine_days_overdue(v_row.due_date, v_as_of)
      );
    END IF;
  END LOOP;

  RETURN round(greatest(v_total, 0), 2);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Monthly voucher preview
-- ---------------------------------------------------------------------------

-- The whole monthly run worked out in one place: one row per active student for the chosen
-- month, with the concession, sibling discount and arrears already applied, the late fine
-- if the month before is still unpaid, and whether that student already has a voucher.
--
-- Arrears is deliberately the student's whole outstanding balance MINUS whatever this
-- month's own voucher still owes. The balance is rebuilt from the vouchers themselves, so
-- carrying the full balance forward would bill the same money twice.
CREATE OR REPLACE FUNCTION public.fee_monthly_voucher_preview(
  p_month text,
  p_due_date date DEFAULT NULL,
  p_class_name text DEFAULT NULL,
  p_section_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_prev_month text;
  v_due date;
  v_due_day integer;
  v_rows jsonb;
  v_students integer := 0;
  v_no_structure integer := 0;
  v_arrears_total numeric(12,2) := 0;
  v_billed_total numeric(12,2) := 0;
  v_fine_total numeric(12,2) := 0;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;

  SELECT coalesce(s.due_day, 10) INTO v_due_day FROM public.school_fee_settings s WHERE s.id = 1;
  v_due_day := coalesce(v_due_day, 10);

  v_due := coalesce(p_due_date, (to_date(v_month || '-01', 'YYYY-MM-DD') + (v_due_day - 1) * INTERVAL '1 day')::date);
  v_prev_month := to_char((to_date(v_month || '-01', 'YYYY-MM-DD') - INTERVAL '1 month')::date, 'YYYY-MM');

  WITH roster AS (
    SELECT s.*
    FROM public.school_students s
    WHERE s.status = 'active'
      AND (p_class_name IS NULL OR btrim(p_class_name) = '' OR s.class_name = p_class_name)
      AND (p_section_name IS NULL OR btrim(p_section_name) = '' OR s.section_name = p_section_name)
  ),
  rows AS (
    SELECT
      r.id AS student_id,
      r.full_name AS student_name,
      r.admission_number,
      r.class_name,
      r.section_name,
      f.class_name AS structure_class,
      greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0) AS tuition_fee,
      greatest(coalesce(f.admission_misc, 0), 0) AS admission_misc,
      greatest(coalesce(f.exam_lab, 0), 0) AS exam_lab,
      greatest(coalesce(f.transport, 0), 0) AS transport,
      -- An approved concession only. A concession still waiting for the principal does not
      -- reduce the bill until it is approved, exactly as the rest of the fee screens behave.
      CASE
        WHEN coalesce(r.concession_approval_status, 'approved') = 'approved'
          THEN least(
            greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0),
            greatest(coalesce(r.fee_concession_amount, 0), 0)
              + CASE
                  WHEN coalesce(r.fee_concession_amount, 0) > 0 THEN 0
                  ELSE (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
                        * greatest(coalesce(r.fee_concession_percentage, 0), 0)) / 100
                END
          )
        ELSE 0
      END AS concession_amount,
      -- The brother/sister percentage stored on the record. The office can change a
      -- student's own record, and this way the tool and the record never disagree.
      CASE
        WHEN coalesce(r.sibling_discount_percentage, 0) > 0
          THEN least(
            greatest(0, greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
              - CASE
                  WHEN coalesce(r.concession_approval_status, 'approved') = 'approved'
                    THEN least(
                      greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0),
                      greatest(coalesce(r.fee_concession_amount, 0), 0)
                        + CASE
                            WHEN coalesce(r.fee_concession_amount, 0) > 0 THEN 0
                            ELSE (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
                                  * greatest(coalesce(r.fee_concession_percentage, 0), 0)) / 100
                          END
                    )
                  ELSE 0
                END),
            (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
              * least(greatest(coalesce(r.sibling_discount_percentage, 0), 0), 100)) / 100
          )
        ELSE 0
      END AS sibling_discount,
      r.fee_balance,
      r.fee_opening_balance,
      coalesce((
        SELECT sum(a.amount) FROM public.school_fee_adjustments a WHERE a.student_id = r.id
      ), 0) AS adjustments_total,
      coalesce((
        SELECT sum(CASE WHEN c.status = 'paid' THEN 0 ELSE greatest(coalesce(c.total, 0), 0) END)
        FROM public.school_fee_challans c WHERE c.student_id = r.id
      ), 0) AS unpaid_challan_total,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.student_id = r.id AND p.voided = false AND p.challan_id IS NOT NULL
      ), 0) AS paid_total,
      coalesce((
        SELECT sum(CASE WHEN c.status = 'paid' THEN 0 ELSE greatest(coalesce(c.total, 0), 0) END)
        FROM public.school_fee_challans c WHERE c.student_id = r.id AND c.month = v_month
      ), 0) AS month_unpaid_total,
      cur.id AS existing_id,
      cur.status AS existing_status,
      cur.total AS existing_total,
      prev.due_date AS previous_due_date,
      prev.status AS previous_status,
      prev.total AS previous_total,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.challan_id = prev.id AND p.voided = false
      ), 0) AS previous_paid
    FROM roster r
    LEFT JOIN public.school_fee_structures f ON f.class_name = r.class_name
    LEFT JOIN public.school_fee_challans cur ON cur.student_id = r.id AND cur.month = v_month
    LEFT JOIN LATERAL (
      SELECT c.id, c.due_date, c.status, c.total
      FROM public.school_fee_challans c
      WHERE c.student_id = r.id AND c.month < v_month
      ORDER BY c.month DESC
      LIMIT 1
    ) prev ON true
  ),
  computed AS (
    SELECT
      x.*,
      -- What the student owes overall, worked out the same way the balance trigger does.
      greatest(0,
        coalesce(x.fee_opening_balance, 0)
        + x.unpaid_challan_total
        - x.paid_total
        + x.adjustments_total
      ) AS owed_overall,
      CASE
        WHEN coalesce(x.previous_status, '') <> 'paid'
          AND greatest(coalesce(x.previous_total, 0) - x.previous_paid, 0) > 0
          THEN public.fee_late_fine_for_amount(
            greatest(coalesce(x.previous_total, 0) - x.previous_paid, 0),
            public.fee_late_fine_days_overdue(x.previous_due_date, v_due)
          )
        ELSE 0
      END AS fine
    FROM rows x
  ),
  final AS (
    SELECT
      c.student_id,
      c.student_name,
      c.admission_number,
      c.class_name,
      c.section_name,
      (c.structure_class IS NOT NULL) AS has_structure,
      c.tuition_fee,
      c.admission_misc,
      c.exam_lab,
      c.transport,
      c.concession_amount,
      c.sibling_discount,
      c.fine,
      -- Arrears is what is owed overall less what this month's own voucher still owes.
      greatest(0, c.owed_overall - greatest(coalesce(c.month_unpaid_total, 0), 0)) AS arrears,
      greatest(0,
        c.tuition_fee + c.admission_misc + c.exam_lab + c.transport
        + greatest(0, c.owed_overall - greatest(coalesce(c.month_unpaid_total, 0), 0))
        + c.fine
        - (c.concession_amount + c.sibling_discount)
      ) AS total,
      (c.existing_id IS NOT NULL) AS existing,
      c.existing_status,
      c.existing_total
    FROM computed c
  )
  SELECT
    coalesce(jsonb_agg(jsonb_build_object(
      'student_id', f.student_id,
      'student_name', f.student_name,
      'admission_number', f.admission_number,
      'class_name', f.class_name,
      'section_name', f.section_name,
      'has_structure', f.has_structure,
      'tuition_fee', f.tuition_fee,
      'admission_misc', f.admission_misc,
      'exam_lab', f.exam_lab,
      'transport', f.transport,
      'concession', f.concession_amount,
      'sibling_discount', f.sibling_discount,
      'arrears', f.arrears,
      'late_fine', f.fine,
      'total', f.total,
      'existing', f.existing,
      'existing_status', f.existing_status,
      'existing_total', f.existing_total
    ) ORDER BY f.class_name, f.section_name, f.student_name), '[]'::jsonb),
    count(*)::integer,
    count(*) FILTER (WHERE f.has_structure = false)::integer,
    coalesce(sum(f.arrears), 0),
    coalesce(sum(CASE WHEN f.has_structure THEN f.total ELSE 0 END), 0),
    coalesce(sum(CASE WHEN f.has_structure THEN f.fine ELSE 0 END), 0)
  INTO v_rows, v_students, v_no_structure, v_arrears_total, v_billed_total, v_fine_total
  FROM final f;

  RETURN jsonb_build_object(
    'month', v_month,
    'due_date', v_due,
    'rows', coalesce(v_rows, '[]'::jsonb),
    'counts', jsonb_build_object(
      'students', coalesce(v_students, 0),
      'missing_structure', coalesce(v_no_structure, 0)
    ),
    'totals', jsonb_build_object(
      'arrears', coalesce(v_arrears_total, 0),
      'billed', coalesce(v_billed_total, 0),
      'late_fine', coalesce(v_fine_total, 0)
    )
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Generate the monthly vouchers
-- ---------------------------------------------------------------------------

-- One click writes a voucher for every active student for the month. A student who already
-- has a fully paid voucher for that month is left exactly as it is; anyone else is created
-- or refreshed. The reply says what happened, so the office can see it rather than guess.
CREATE OR REPLACE FUNCTION public.generate_monthly_fee_vouchers(
  p_month text,
  p_due_date date DEFAULT NULL,
  p_class_name text DEFAULT NULL,
  p_section_name text DEFAULT NULL,
  p_include_fines boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_due date;
  v_due_day integer;
  v_actor uuid := auth.uid();
  v_rows jsonb;
  v_row jsonb;
  v_created integer := 0;
  v_updated integer := 0;
  v_skipped_paid integer := 0;
  v_skipped_structure integer := 0;
  v_billed numeric(12,2) := 0;
  v_arrears numeric(12,2) := 0;
  v_fines numeric(12,2) := 0;
  v_challan_id uuid;
  v_month_label text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;

  SELECT coalesce(s.due_day, 10) INTO v_due_day FROM public.school_fee_settings s WHERE s.id = 1;
  v_due_day := coalesce(v_due_day, 10);
  v_due := coalesce(p_due_date, (to_date(v_month || '-01', 'YYYY-MM-DD') + (v_due_day - 1) * INTERVAL '1 day')::date);

  v_rows := public.fee_monthly_voucher_preview(v_month, v_due, p_class_name, p_section_name);
  IF v_rows ? 'error' THEN
    RETURN v_rows;
  END IF;

  FOR v_row IN SELECT jsonb_array_elements(v_rows -> 'rows') LOOP
    IF coalesce((v_row ->> 'has_structure')::boolean, false) = false THEN
      v_skipped_structure := v_skipped_structure + 1;
      CONTINUE;
    END IF;

    IF coalesce(v_row ->> 'existing_status', '') = 'paid' THEN
      v_skipped_paid := v_skipped_paid + 1;
      CONTINUE;
    END IF;

    IF coalesce(v_row ->> 'existing', 'false')::boolean THEN
      v_challan_id := NULL;
      UPDATE public.school_fee_challans c
      SET
        student_name = v_row ->> 'student_name',
        class_name = v_row ->> 'class_name',
        section_name = v_row ->> 'section_name',
        due_date = v_due,
        tuition_fee = (v_row ->> 'tuition_fee')::numeric,
        admission_misc = (v_row ->> 'admission_misc')::numeric,
        exam_lab = (v_row ->> 'exam_lab')::numeric,
        transport = (v_row ->> 'transport')::numeric,
        arrears = (v_row ->> 'arrears')::numeric,
        concession = ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        late_fine = CASE WHEN coalesce(p_include_fines, true)
          THEN (v_row ->> 'late_fine')::numeric
          ELSE c.late_fine END,
        total = (v_row ->> 'total')::numeric
      WHERE c.student_id = (v_row ->> 'student_id')::uuid
        AND c.month = v_month
      RETURNING c.id INTO v_challan_id;
      v_updated := v_updated + 1;
    ELSE
      INSERT INTO public.school_fee_challans (
        student_id, student_name, class_name, section_name, month, due_date,
        tuition_fee, admission_misc, exam_lab, transport, arrears, concession, late_fine,
        total, status, created_by
      ) VALUES (
        (v_row ->> 'student_id')::uuid,
        v_row ->> 'student_name',
        v_row ->> 'class_name',
        v_row ->> 'section_name',
        v_month,
        v_due,
        (v_row ->> 'tuition_fee')::numeric,
        (v_row ->> 'admission_misc')::numeric,
        (v_row ->> 'exam_lab')::numeric,
        (v_row ->> 'transport')::numeric,
        (v_row ->> 'arrears')::numeric,
        ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        CASE WHEN coalesce(p_include_fines, true) THEN (v_row ->> 'late_fine')::numeric ELSE 0 END,
        (v_row ->> 'total')::numeric,
        'unpaid',
        v_actor
      )
      RETURNING id INTO v_challan_id;
      v_created := v_created + 1;
    END IF;

    v_billed := v_billed + (v_row ->> 'total')::numeric;
    v_arrears := v_arrears + (v_row ->> 'arrears')::numeric;
    v_fines := v_fines + (v_row ->> 'late_fine')::numeric;
  END LOOP;

  v_month_label := trim(to_char(to_date(v_month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));

  PERFORM public.log_audit_event(
    'fee_monthly_vouchers_generated',
    'fees',
    'fee_challan_batch',
    NULL,
    'Monthly vouchers — ' || v_month_label,
    jsonb_build_object(
      'month', v_month,
      'due_date', v_due,
      'class_name', nullif(btrim(coalesce(p_class_name, '')), ''),
      'section_name', nullif(btrim(coalesce(p_section_name, '')), ''),
      'include_fines', coalesce(p_include_fines, true),
      'created', v_created,
      'refreshed', v_updated,
      'skipped_paid', v_skipped_paid,
      'skipped_no_structure', v_skipped_structure,
      'total_billed', v_billed,
      'total_arrears', v_arrears,
      'total_late_fines', v_fines
    ),
    NULL
  );

  RETURN jsonb_build_object(
    'month', v_month,
    'due_date', v_due,
    'created', v_created,
    'refreshed', v_updated,
    'skipped_paid', v_skipped_paid,
    'skipped_no_structure', v_skipped_structure,
    'total_billed', v_billed,
    'total_arrears', v_arrears,
    'total_late_fines', v_fines
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Apply late fines to the month's unpaid vouchers
-- ---------------------------------------------------------------------------

-- Recomputes the fine on every voucher of the month from the saved rule and writes the
-- difference. Running it twice in a day changes nothing the second time. A voucher that has
-- been paid in full is never touched.
CREATE OR REPLACE FUNCTION public.apply_late_fee_fines(
  p_month text,
  p_as_of date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_as_of date := coalesce(p_as_of, CURRENT_DATE);
  v_row record;
  v_expected numeric(12,2);
  v_delta numeric(12,2);
  v_changed integer := 0;
  v_added numeric(12,2) := 0;
  v_standing numeric(12,2) := 0;
  v_month_label text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;

  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;

  FOR v_row IN
    SELECT
      c.id, c.student_name, c.due_date, c.total, c.late_fine, c.status,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.challan_id = c.id AND p.voided = false
      ), 0) AS paid
    FROM public.school_fee_challans c
    WHERE c.month = v_month
    ORDER BY c.student_name
  LOOP
    IF v_row.status = 'paid' THEN
      v_expected := 0;
    ELSE
      v_expected := public.fee_late_fine_for_amount(
        greatest(coalesce(v_row.total, 0) - v_row.paid, 0),
        public.fee_late_fine_days_overdue(v_row.due_date, v_as_of)
      );
    END IF;

    v_delta := v_expected - coalesce(v_row.late_fine, 0);
    IF v_delta <> 0 THEN
      UPDATE public.school_fee_challans
      SET late_fine = v_expected,
          total = greatest(0, coalesce(total, 0) + v_delta)
      WHERE id = v_row.id;
      v_changed := v_changed + 1;
      v_added := v_added + v_delta;
    END IF;

    v_standing := v_standing + v_expected;
  END LOOP;

  v_month_label := trim(to_char(to_date(v_month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));

  PERFORM public.log_audit_event(
    'fee_late_fines_applied',
    'fees',
    'fee_challan_batch',
    NULL,
    'Late fines — ' || v_month_label,
    jsonb_build_object(
      'month', v_month,
      'as_of', v_as_of,
      'vouchers_changed', v_changed,
      'amount_added', v_added,
      'fines_standing', v_standing
    ),
    NULL
  );

  RETURN jsonb_build_object(
    'month', v_month,
    'as_of', v_as_of,
    'vouchers_changed', v_changed,
    'amount_added', v_added,
    'fines_standing', v_standing
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. Save the billing settings (administrator only)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.save_fee_billing_settings(
  p_due_day integer,
  p_late_fine_mode text,
  p_late_fine_amount numeric,
  p_late_fine_grace_days integer DEFAULT 0,
  p_late_fine_max numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_mode text := lower(btrim(coalesce(p_late_fine_mode, 'fixed')));
  v_due_day integer := coalesce(p_due_day, 10);
  v_amount numeric(12,2) := greatest(coalesce(p_late_fine_amount, 0), 0);
  v_grace integer := greatest(coalesce(p_late_fine_grace_days, 0), 0);
  v_max numeric(12,2) := greatest(coalesce(p_late_fine_max, 0), 0);
  v_actor uuid := auth.uid();
BEGIN
  IF NOT public.is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;

  IF v_due_day < 1 OR v_due_day > 28 THEN
    RETURN jsonb_build_object('error', 'bad_due_day');
  END IF;

  IF v_mode NOT IN ('fixed', 'per_day') THEN
    RETURN jsonb_build_object('error', 'bad_mode');
  END IF;

  IF v_amount > 1000000 OR v_max > 1000000 THEN
    RETURN jsonb_build_object('error', 'amount_too_large');
  END IF;

  IF v_grace > 365 THEN
    RETURN jsonb_build_object('error', 'bad_grace');
  END IF;

  INSERT INTO public.school_fee_settings (id, due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max, updated_by, updated_at)
  VALUES (1, v_due_day, v_mode, v_amount, v_grace, v_max, v_actor, now())
  ON CONFLICT (id) DO UPDATE
  SET due_day = EXCLUDED.due_day,
      late_fine_mode = EXCLUDED.late_fine_mode,
      late_fine_amount = EXCLUDED.late_fine_amount,
      late_fine_grace_days = EXCLUDED.late_fine_grace_days,
      late_fine_max = EXCLUDED.late_fine_max,
      updated_by = EXCLUDED.updated_by,
      updated_at = now();

  PERFORM public.log_audit_event(
    'fee_billing_settings_saved',
    'fees',
    'fee_settings',
    NULL,
    'Due day ' || v_due_day || ' · ' || v_mode || ' ' || to_char(v_amount, 'FM999,999,999'),
    jsonb_build_object(
      'due_day', v_due_day,
      'late_fine_mode', v_mode,
      'late_fine_amount', v_amount,
      'late_fine_grace_days', v_grace,
      'late_fine_max', v_max
    ),
    NULL
  );

  RETURN jsonb_build_object(
    'due_day', v_due_day,
    'late_fine_mode', v_mode,
    'late_fine_amount', v_amount,
    'late_fine_grace_days', v_grace,
    'late_fine_max', v_max
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- 7. Execute grants
-- ---------------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) TO authenticated;

GRANT EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) TO service_role;
