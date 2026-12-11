/*
# Add staff message columns to principal_message

1. Purpose
   The principal can now save two separate motivational messages:
   - The existing greeting/body shown on the Student/Parent portal.
   - A new staff greeting/body shown on Teacher, Accountant and Office
     Assistant dashboards.
   Both share the same photo, principal_name and designation.

2. Modified Tables
   - `principal_message`
     - `staff_greeting` (text, not null, default 'Dear Colleagues,')
     - `staff_body` (text, not null, default staff motivational message)
   The existing `greeting` and `body` columns remain and are used for the
   Student/Parent portal card.

3. Security
   No policy changes — the existing admin-only INSERT/UPDATE policies
   cover the new columns automatically.
*/

ALTER TABLE principal_message
  ADD COLUMN IF NOT EXISTS staff_greeting text NOT NULL DEFAULT 'Dear Colleagues,';

ALTER TABLE principal_message
  ADD COLUMN IF NOT EXISTS staff_body text NOT NULL DEFAULT 'Thank you for your dedication and hard work. Together, we shape the future of every student who walks through our doors. Let us continue to inspire, guide, and nurture with passion and integrity.';
