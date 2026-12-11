REVOKE EXECUTE ON FUNCTION public.admin_set_password(uuid, text, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.recompute_student_fee_balance() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.staff_meeting_set_approval() FROM PUBLIC, anon;