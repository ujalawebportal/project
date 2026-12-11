REVOKE ALL ON public.school_ledger_accounts FROM anon;
REVOKE ALL ON public.school_expenses FROM anon;
REVOKE ALL ON public.school_other_income FROM anon;

REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_ledger_accounts FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_expenses FROM authenticated;
REVOKE TRUNCATE, REFERENCES, TRIGGER ON public.school_other_income FROM authenticated;