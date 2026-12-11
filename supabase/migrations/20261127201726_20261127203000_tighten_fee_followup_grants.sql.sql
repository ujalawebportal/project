/*
# Tighten privileges on the fee follow-up log

## 1. Why this migration exists
Creating a table in this project leaves the `anon` and `authenticated` roles holding the
full set of table privileges (SELECT, INSERT, UPDATE, DELETE and more) that the schema's
default privileges hand out. The previous migration granted the narrow set the app needs
but did not first take those defaults away, so the intended restriction was not actually
in force: a signed-in client still held a table-wide INSERT and an UPDATE privilege.

## 2. What changes
- `anon` loses every privilege on `school_fee_followups`. Nothing about this table is
  reachable without signing in.
- `authenticated` keeps only the three things the app uses:
  - SELECT, so staff and the administrator can read the follow-up log and the audit.
  - DELETE, so an administrator can remove a mistaken entry (the row policy limits this
    to administrators).
  - INSERT on the nine columns a caller legitimately supplies. The timestamp, the
    identity of the person logging the call, and the student's name, class and balance
    are written by the database's trigger and cannot be supplied from the browser.
- The table-wide INSERT and the table-wide UPDATE that the defaults left behind are
  removed. There is deliberately no UPDATE privilege at all: a logged follow-up is a
  record of something that happened and must not be editable afterwards.

## 3. Security
- Row level security remains enabled and all four policies are untouched; this migration
  only narrows the underlying privileges, so it can never widen access.
- No data is read, written or deleted. No table, column, policy or function is dropped.
*/

REVOKE ALL ON public.school_fee_followups FROM anon, authenticated;

GRANT SELECT, DELETE ON public.school_fee_followups TO authenticated;

GRANT INSERT (
  student_id, outcome, promised_date, remarks,
  voice_url, voice_name, voice_seconds, screenshot_url, screenshot_name
) ON public.school_fee_followups TO authenticated;

REVOKE ALL ON public.school_fee_followup_latest FROM anon, authenticated;
GRANT SELECT ON public.school_fee_followup_latest TO authenticated;
