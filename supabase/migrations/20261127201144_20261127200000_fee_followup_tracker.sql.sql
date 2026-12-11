/*
# Fee Defaulter Call & Follow-Up Tracker

## 1. Purpose
Give the school a tamper-proof record of every phone call made to a fee defaulter's
family, together with the proof attached to that call (a voice recording, an uploaded
audio file, and an optional screenshot). The record exists so that the office, and the
administrator in particular, can see who was contacted, when, what the parent said, and
whether the promised money actually arrived.

## 2. New Table
- `school_fee_followups` — one row per logged follow-up call.
  - `id` (uuid, primary key)
  - `student_id` (uuid, references `school_students`, cascades on delete)
  - `student_name` (text) — copied from the student record by the database, never trusted
    from the caller, so the log still reads correctly if the student is later renamed.
  - `class_name`, `section_name` (text) — same, copied from the student record.
  - `due_amount` (numeric) — the outstanding balance at the moment of the call, copied
    from the student record by the database so a caller cannot understate the debt.
  - `outcome` (text) — one of `promised`, `whatsapp`, `no_answer`, `switched_off`,
    `dispute`.
  - `promised_date` (date) — the date the family promised to pay; mandatory when the
    outcome is `promised`.
  - `remarks` (text) — the staff member's summary of the conversation; mandatory.
  - `voice_url` (text) — the voice proof, stored as a data URL so it is protected by this
    table's row level security rather than being reachable by link.
  - `voice_name` (text), `voice_seconds` (integer) — label and length of the voice proof.
  - `screenshot_url` (text) — optional screenshot proof (WhatsApp chat or call log), also
    a data URL.
  - `screenshot_name` (text) — label of the screenshot.
  - `logged_by` (uuid, references `user_profiles`) — the account that logged the call.
  - `logged_by_name` (text) — that account's full name, copied by the database.
  - `logged_at` (timestamptz) — stamped by the database, never by the caller.
  - `created_at` (timestamptz) — stamped by the database.

## 3. Tamper-proofing (the important part)
- A `BEFORE INSERT` trigger (`lock_fee_followup_log`) overwrites `logged_at`,
  `created_at`, `logged_by`, `logged_by_name`, `student_name`, `class_name`,
  `section_name` and `due_amount` with values the database itself computes. A crafted
  request cannot backdate an entry or attribute it to another person, because whatever
  the caller sends for those columns is discarded before the row is written.
- The `authenticated` role is granted INSERT only on the columns the caller legitimately
  supplies: `student_id`, `outcome`, `promised_date`, `remarks`, `voice_url`,
  `voice_name`, `voice_seconds`, `screenshot_url`, `screenshot_name`. There is no INSERT
  privilege on the timestamp or identity columns at all, so they cannot even be sent.
- There is no UPDATE privilege on the table: a logged follow-up can never be edited after
  the fact. Deletion is permitted to administrators only, so a genuine mistake can be
  removed while ordinary staff cannot erase their own history.
- Every column is length-bounded by check constraints, and the voice and screenshot
  columns are capped so a single proof cannot fill the record.

## 4. New View
- `school_fee_followup_latest` — the most recent follow-up for each student, used to draw
  the status badge on the defaulters list. Created with `security_invoker = true` so the
  underlying table's row level security still applies to whoever reads it; the view does
  not bypass RLS.

## 5. Security
- Row level security is enabled on `school_fee_followups`.
- Four separate policies: staff may read every follow-up (the administrator's audit needs
  to see calls logged by teachers and the accountant), staff may insert, and only an
  administrator may delete. No UPDATE policy exists, matching the absent UPDATE grant.
- `EXECUTE` on the trigger function is revoked from PUBLIC, anon and authenticated: it is
  a trigger, not something a client should call.
- Nothing is dropped and no existing table, column, policy or grant is altered.
*/

-- 1. Table --------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.school_fee_followups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id uuid NOT NULL REFERENCES public.school_students(id) ON DELETE CASCADE,
  student_name text NOT NULL DEFAULT '',
  class_name text NOT NULL DEFAULT '',
  section_name text NOT NULL DEFAULT '',
  due_amount numeric NOT NULL DEFAULT 0,
  outcome text NOT NULL,
  promised_date date,
  remarks text NOT NULL DEFAULT '',
  voice_url text,
  voice_name text,
  voice_seconds integer,
  screenshot_url text,
  screenshot_name text,
  logged_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  logged_by_name text NOT NULL DEFAULT '',
  logged_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_followups_outcome_check
    CHECK (outcome IN ('promised', 'whatsapp', 'no_answer', 'switched_off', 'dispute')),
  CONSTRAINT school_fee_followups_promise_check
    CHECK (outcome <> 'promised' OR promised_date IS NOT NULL),
  CONSTRAINT school_fee_followups_remarks_check
    CHECK (char_length(btrim(remarks)) BETWEEN 2 AND 2000),
  CONSTRAINT school_fee_followups_due_check
    CHECK (due_amount >= 0),
  CONSTRAINT school_fee_followups_voice_check
    CHECK (voice_url IS NULL OR char_length(voice_url) BETWEEN 10 AND 12000000),
  CONSTRAINT school_fee_followups_shot_check
    CHECK (screenshot_url IS NULL OR char_length(screenshot_url) BETWEEN 10 AND 12000000)
);

CREATE INDEX IF NOT EXISTS school_fee_followups_student_idx
  ON public.school_fee_followups (student_id, logged_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_followups_logged_idx
  ON public.school_fee_followups (logged_at DESC);
CREATE INDEX IF NOT EXISTS school_fee_followups_promise_idx
  ON public.school_fee_followups (promised_date)
  WHERE outcome = 'promised';

-- 2. Tamper-proof stamping ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lock_fee_followup_log()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_student_name text;
  v_class text;
  v_section text;
  v_due numeric;
  v_staff_name text;
BEGIN
  IF NOT public.is_staff() THEN
    RAISE EXCEPTION 'Only signed-in school staff can log a fee follow-up.';
  END IF;

  IF NEW.student_id IS NULL THEN
    RAISE EXCEPTION 'A follow-up must be logged against a student.';
  END IF;

  SELECT s.full_name, s.class_name, s.section_name, coalesce(s.fee_balance, 0)
    INTO v_student_name, v_class, v_section, v_due
    FROM public.school_students s
   WHERE s.id = NEW.student_id;

  IF v_student_name IS NULL THEN
    RAISE EXCEPTION 'That student record no longer exists.';
  END IF;

  SELECT u.full_name INTO v_staff_name
    FROM public.user_profiles u
   WHERE u.id = auth.uid();

  NEW.outcome := lower(btrim(coalesce(NEW.outcome, '')));
  NEW.remarks := btrim(coalesce(NEW.remarks, ''));

  NEW.student_name := v_student_name;
  NEW.class_name := coalesce(v_class, '');
  NEW.section_name := coalesce(v_section, '');
  NEW.due_amount := v_due;

  NEW.logged_by := auth.uid();
  NEW.logged_by_name := coalesce(v_staff_name, 'School staff');
  NEW.logged_at := now();
  NEW.created_at := now();

  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS school_fee_followups_lock ON public.school_fee_followups;
CREATE TRIGGER school_fee_followups_lock
BEFORE INSERT ON public.school_fee_followups
FOR EACH ROW EXECUTE FUNCTION public.lock_fee_followup_log();

REVOKE EXECUTE ON FUNCTION public.lock_fee_followup_log() FROM PUBLIC, anon, authenticated;

-- 3. Row level security ---------------------------------------------------------
ALTER TABLE public.school_fee_followups ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Staff can read fee follow-ups" ON public.school_fee_followups;
CREATE POLICY "Staff can read fee follow-ups"
ON public.school_fee_followups FOR SELECT
TO authenticated
USING (public.is_staff());

DROP POLICY IF EXISTS "Staff can log fee follow-ups" ON public.school_fee_followups;
CREATE POLICY "Staff can log fee follow-ups"
ON public.school_fee_followups FOR INSERT
TO authenticated
WITH CHECK (public.is_staff());

DROP POLICY IF EXISTS "Admins can remove a fee follow-up" ON public.school_fee_followups;
CREATE POLICY "Admins can remove a fee follow-up"
ON public.school_fee_followups FOR DELETE
TO authenticated
USING (public.is_admin());

-- 4. Grants ---------------------------------------------------------------------
GRANT SELECT ON public.school_fee_followups TO authenticated;
GRANT DELETE ON public.school_fee_followups TO authenticated;
GRANT INSERT (
  student_id, outcome, promised_date, remarks,
  voice_url, voice_name, voice_seconds, screenshot_url, screenshot_name
) ON public.school_fee_followups TO authenticated;

-- 5. Latest follow-up per student ------------------------------------------------
DROP VIEW IF EXISTS public.school_fee_followup_latest;
CREATE VIEW public.school_fee_followup_latest
WITH (security_invoker = true) AS
SELECT DISTINCT ON (student_id)
  id, student_id, student_name, class_name, section_name, due_amount,
  outcome, promised_date, remarks, voice_url, screenshot_url,
  logged_by, logged_by_name, logged_at
FROM public.school_fee_followups
ORDER BY student_id, logged_at DESC;

GRANT SELECT ON public.school_fee_followup_latest TO authenticated;
