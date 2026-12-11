/*
# Add a bank account title to the school payment details

1. Modified table: `school_payment_settings`
   - New column `bank_account_name` (text, not null, default empty) — the name the
     bank account is held in, printed under "Bank transfer" on the challan beside
     the bank name and account / IBAN number. Separate from `easypaisa_account_name`.
2. Security
   - No policy, grant or function changes.
3. Notes
   - Column added with IF NOT EXISTS; idempotent.
*/

ALTER TABLE public.school_payment_settings
  ADD COLUMN IF NOT EXISTS bank_account_name text NOT NULL DEFAULT '';
