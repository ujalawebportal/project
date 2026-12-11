ALTER TABLE public.school_payment_settings
  ADD COLUMN IF NOT EXISTS bank_account_name text NOT NULL DEFAULT '';