ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS photo_url text;

GRANT UPDATE (photo_url) ON public.user_profiles TO authenticated;