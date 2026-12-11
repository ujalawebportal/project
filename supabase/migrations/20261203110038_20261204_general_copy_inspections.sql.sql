/*
# General Copy Inspection (Admin & Office Assistant)

1. New Tables
- `school_copy_inspections`: standalone notebook/copy inspections, independent of the daily
  diary. Columns: id, inspection_date (date), class_name, section_name (nullable), subject,
  teacher_id (FK -> user_profiles), teacher_name, students_checked (text summary of the
  sample copies seen), students_notified (integer count), check_regular_sign,
  check_mistakes_corrected, check_index_dates, check_neatness (four checklist booleans),
  outcome ('praise' | 'warning' | 'fine'), stars (1..5 when praise), fine_amount (when
  fine), fined boolean, notify_parent boolean, remarks, inspected_by, inspected_by_name,
  created_at.
2. Modified Tables
- `school_diary_fines`: ADD COLUMN inspection_id uuid (nullable) so a fine raised from a
  general inspection is traceable separately from diary-audit fines. Additive only.
3. New Functions
- `copy_inspection_save(...)`: SECURITY DEFINER RPC — admin/office assistant records an
  inspection; when outcome is 'fine' with amount > 0 it also inserts a pending
  `school_diary_fines` row carrying the inspection_id, so the fine flows into payroll
  exactly like diary-audit fines.
4. Security
- RLS enabled. SELECT for all authenticated staff (feeds the public performance board).
- INSERT only for diary managers (admin/office assistant) via the can_manage_diary()
  helper. No UPDATE/DELETE for clients.
- Grants: SELECT + INSERT to authenticated; EXECUTE on the new function to authenticated,
  revoked from PUBLIC and anon.
5. Notes
- Idempotent: IF NOT EXISTS / DROP POLICY IF EXISTS / CREATE OR REPLACE.
- Parent notifications ("Notify Parent about Copy Neatness") are written client-side into
  the existing `school_portal_notifications` table, which already permits staff inserts.
*/

-- ───────────────────────── 1. Table ─────────────────────────

CREATE TABLE IF NOT EXISTS public.school_copy_inspections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inspection_date date NOT NULL DEFAULT current_date,
  class_name text NOT NULL,
  section_name text,
  subject text NOT NULL,
  teacher_id uuid REFERENCES public.user_profiles (id) ON DELETE SET NULL,
  teacher_name text NOT NULL DEFAULT '',
  students_checked text NOT NULL DEFAULT '',
  students_notified integer NOT NULL DEFAULT 0,
  check_regular_sign boolean NOT NULL DEFAULT false,
  check_mistakes_corrected boolean NOT NULL DEFAULT false,
  check_index_dates boolean NOT NULL DEFAULT false,
  check_neatness boolean NOT NULL DEFAULT false,
  outcome text NOT NULL CHECK (outcome IN ('praise', 'warning', 'fine')),
  stars integer CHECK (stars IS NULL OR stars BETWEEN 1 AND 5),
  fine_amount numeric(12,2) CHECK (fine_amount IS NULL OR fine_amount >= 0),
  fined boolean NOT NULL DEFAULT false,
  notify_parent boolean NOT NULL DEFAULT false,
  remarks text NOT NULL DEFAULT '',
  inspected_by uuid NOT NULL DEFAULT auth.uid(),
  inspected_by_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS school_copy_inspections_date_idx
  ON public.school_copy_inspections (inspection_date);
CREATE INDEX IF NOT EXISTS school_copy_inspections_teacher_idx
  ON public.school_copy_inspections (teacher_id);

ALTER TABLE public.school_copy_inspections ENABLE ROW LEVEL SECURITY;

-- ───────────────────────── 2. Fine ledger trace column ─────────────────────────

ALTER TABLE public.school_diary_fines
  ADD COLUMN IF NOT EXISTS inspection_id uuid;

-- ───────────────────────── 3. RLS policies ─────────────────────────

DROP POLICY IF EXISTS "inspections_select_all_staff" ON public.school_copy_inspections;
CREATE POLICY "inspections_select_all_staff" ON public.school_copy_inspections
FOR SELECT TO authenticated
USING (true);

DROP POLICY IF EXISTS "inspections_insert_managers" ON public.school_copy_inspections;
CREATE POLICY "inspections_insert_managers" ON public.school_copy_inspections
FOR INSERT TO authenticated
WITH CHECK (public.can_manage_diary());

GRANT SELECT, INSERT ON public.school_copy_inspections TO authenticated;

-- ───────────────────────── 4. Save RPC ─────────────────────────

CREATE OR REPLACE FUNCTION public.copy_inspection_save(
  p_inspection_date date,
  p_class_name text,
  p_section_name text,
  p_subject text,
  p_teacher_id uuid,
  p_teacher_name text,
  p_students_checked text,
  p_check_regular_sign boolean,
  p_check_mistakes_corrected boolean,
  p_check_index_dates boolean,
  p_check_neatness boolean,
  p_outcome text,
  p_stars integer DEFAULT NULL,
  p_fine_amount numeric DEFAULT NULL,
  p_notify_parent boolean DEFAULT false,
  p_remarks text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_inspection_id uuid;
  v_fined boolean;
  v_fine numeric;
BEGIN
  IF NOT public.can_manage_diary() THEN
    RAISE EXCEPTION 'Only an administrator or office assistant can record an inspection';
  END IF;

  IF p_outcome NOT IN ('praise', 'warning', 'fine') THEN
    RAISE EXCEPTION 'Choose an outcome';
  END IF;
  IF p_teacher_id IS NULL THEN
    RAISE EXCEPTION 'Choose the assigned teacher';
  END IF;

  v_fined := (p_outcome = 'fine' AND coalesce(p_fine_amount, 0) > 0);
  v_fine := CASE WHEN v_fined THEN round(greatest(p_fine_amount, 0), 2) ELSE NULL END;

  INSERT INTO public.school_copy_inspections (
    inspection_date, class_name, section_name, subject, teacher_id, teacher_name,
    students_checked, check_regular_sign, check_mistakes_corrected,
    check_index_dates, check_neatness, outcome, stars, fine_amount, fined,
    notify_parent, remarks, inspected_by, inspected_by_name
  )
  VALUES (
    coalesce(p_inspection_date, current_date), p_class_name, nullif(p_section_name, ''),
    p_subject, p_teacher_id, coalesce(p_teacher_name, ''),
    coalesce(p_students_checked, ''), coalesce(p_check_regular_sign, false),
    coalesce(p_check_mistakes_corrected, false), coalesce(p_check_index_dates, false),
    coalesce(p_check_neatness, false), p_outcome,
    CASE WHEN p_outcome = 'praise' THEN p_stars ELSE NULL END,
    CASE WHEN v_fined THEN v_fine ELSE NULL END,
    v_fined, coalesce(p_notify_parent, false), coalesce(p_remarks, ''),
    auth.uid(),
    coalesce((SELECT full_name FROM public.user_profiles WHERE id = auth.uid()), '')
  )
  RETURNING id INTO v_inspection_id;

  IF v_fined THEN
    INSERT INTO public.school_diary_fines (staff_user_id, staff_name, fine_date, amount, status, inspection_id)
    VALUES (p_teacher_id,
            coalesce((SELECT full_name FROM public.user_profiles WHERE id = p_teacher_id), p_teacher_name),
            coalesce(p_inspection_date, current_date), v_fine, 'pending', v_inspection_id);
  END IF;

  RETURN jsonb_build_object('id', v_inspection_id, 'fined', v_fined, 'fine_amount', v_fine);
END $$;

REVOKE EXECUTE ON FUNCTION public.copy_inspection_save(date, text, text, text, uuid, text, text, boolean, boolean, boolean, boolean, text, integer, numeric, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_inspection_save(date, text, text, text, uuid, text, text, boolean, boolean, boolean, boolean, text, integer, numeric, boolean, text) TO authenticated;
