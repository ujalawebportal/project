/*
# Class-specific sections

## 1. Purpose
Until now the whole school shared one list of section names (A, B, C, D). The school
wants each class to keep its own list — Nursery can have Rose and Jasmine, Prep can have
Orange and Red, while Class 1 keeps A and B. Every Class + Section dropdown in the app
must then offer only the sections that belong to the selected class.

## 2. What changes

### `school_sections` becomes the per-class section list
The existing `school_sections` table already keys a row by (class_name, section_name) and
already carries the class teacher and capacity for that class section. It now also carries
the order the sections are shown in.
- ADD COLUMN `sort_order` integer NOT NULL DEFAULT 0 — display order within the class

It is seeded for every class in `school_class_names` with the four names the app has always
shipped (A, B, C, D), and with any (class, section) pair already used by a student, a
timetable row or a fee challan, so no existing record is left without a section. Seeding
uses ON CONFLICT DO NOTHING, so it is safe to re-run and never overwrites a row the school
already has. Existing rows, columns, policies and data are untouched.

### `school_section_names` is kept but no longer drives the dropdowns
The old global list stays in place so nothing that still reads it breaks, but the
application now reads sections per class from `school_sections`.

## 3. Functions
- `add_class_section(p_class, p_name)` — add a section to one class, at the end.
- `rename_class_section(p_class, p_from, p_to)` — rename a section for one class only and
  move every record for that class and section across in the same step: students,
  timetable, homework and its alerts, absentee alerts, sent messages, fee challans,
  teacher subject assignments, gallery media, live classes and fee follow-ups.
- `remove_class_section(p_class, p_name)` — remove a section from one class, refusing if
  any record still uses it.
- `set_class_section_order(p_class, p_names)` — save the order for one class.
- `class_section_usage(p_class)` — how many records use each section of one class.

## 4. Security
- RLS stays enabled on `school_sections`.
- Reading is allowed for any signed-in member of staff, because every dropdown reads it.
- The write functions are SECURITY DEFINER, check `is_admin()` inside, and are revoked
  from PUBLIC and anon and granted to authenticated only.
- Nothing is dropped and no data is deleted.
*/

-- ---------------------------------------------------------------------------
-- 1. Order column on the per-class section list
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'school_sections' AND column_name = 'sort_order'
  ) THEN
    ALTER TABLE public.school_sections ADD COLUMN sort_order integer NOT NULL DEFAULT 0;
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 2. Seed each class with the names the app already uses, plus any name already
--    on a record for that class, so no record is left without a section.
-- ---------------------------------------------------------------------------
INSERT INTO public.school_sections (class_name, section_name, sort_order)
SELECT c.class_name, s.section_name, s.sort_order
FROM public.school_class_names c
CROSS JOIN public.school_section_names s
ON CONFLICT (class_name, section_name) DO NOTHING;

INSERT INTO public.school_sections (class_name, section_name, sort_order)
SELECT btrim(used.class_name), btrim(used.section_name),
       1000 + row_number() OVER (ORDER BY btrim(used.class_name), btrim(used.section_name))
FROM (
  SELECT class_name, section_name FROM public.school_students
  UNION
  SELECT class_name, section_name FROM public.school_timetables
  UNION
  SELECT class_name, section_name FROM public.school_fee_challans
) AS used
WHERE nullif(btrim(coalesce(used.class_name, '')), '') IS NOT NULL
  AND nullif(btrim(coalesce(used.section_name, '')), '') IS NOT NULL
ON CONFLICT (class_name, section_name) DO NOTHING;

-- ---------------------------------------------------------------------------
-- 3. How many records use each section of one class
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.class_section_usage(p_class text)
RETURNS TABLE (section_name text, students bigint, others bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT s.section_name,
         (SELECT count(*) FROM public.school_students x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name)),
         (SELECT count(*) FROM public.school_timetables x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
       + (SELECT count(*) FROM public.school_homework x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
       + (SELECT count(*) FROM public.school_fee_challans x
           WHERE btrim(coalesce(x.class_name, '')) = btrim(coalesce(p_class, ''))
             AND btrim(coalesce(x.section_name, '')) = btrim(s.section_name))
  FROM public.school_sections s
  WHERE btrim(coalesce(s.class_name, '')) = btrim(coalesce(p_class, ''))
  ORDER BY s.sort_order, s.section_name;
$$;

REVOKE ALL ON FUNCTION public.class_section_usage(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.class_section_usage(text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Adding a section to one class
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.add_class_section(p_class text, p_name text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_next integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can add sections';
  END IF;
  IF v_class = '' OR v_name = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_class_names WHERE btrim(class_name) = v_class) THEN
    RAISE EXCEPTION 'That class is not in the list';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name) THEN
    RAISE EXCEPTION 'This class already has a section with that name';
  END IF;

  SELECT coalesce(max(sort_order), 0) + 1 INTO v_next
  FROM public.school_sections WHERE btrim(class_name) = v_class;

  INSERT INTO public.school_sections (class_name, section_name, sort_order)
  VALUES (v_class, v_name, v_next);

  RETURN jsonb_build_object('section_name', v_name, 'sort_order', v_next);
END;
$$;

REVOKE ALL ON FUNCTION public.add_class_section(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.add_class_section(text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. Renaming a section moves every record for that class with it
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rename_class_section(p_class text, p_from text, p_to text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_from text := btrim(coalesce(p_from, ''));
  v_to text := btrim(coalesce(p_to, ''));
  v_students integer := 0;
  v_others integer := 0;
  v_step integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can rename sections';
  END IF;
  IF v_class = '' OR v_from = '' OR v_to = '' THEN
    RAISE EXCEPTION 'Enter the section name';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('section_name', v_to, 'students', 0, 'others', 0);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_from) THEN
    RAISE EXCEPTION 'That section is not in this class';
  END IF;
  IF EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_to) THEN
    RAISE EXCEPTION 'This class already has a section with that name';
  END IF;

  UPDATE public.school_students SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_students := v_students + v_step;

  UPDATE public.school_sections SET section_name = v_to
   WHERE btrim(class_name) = v_class AND btrim(section_name) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_timetables SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_homework SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_homework_alerts SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_absentee_queue SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_sms_log SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_fee_challans SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_staff_subject_assignments SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_gallery_media SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_live_classes SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  UPDATE public.school_fee_followups SET section_name = v_to
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_from;
  GET DIAGNOSTICS v_step = ROW_COUNT; v_others := v_others + v_step;

  RETURN jsonb_build_object('section_name', v_to, 'students', v_students, 'others', v_others);
END;
$$;

REVOKE ALL ON FUNCTION public.rename_class_section(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rename_class_section(text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. Removing a section from one class, refusing while records still use it
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.remove_class_section(p_class text, p_name text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_students integer := 0;
  v_others integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can remove sections';
  END IF;
  IF v_class = '' OR v_name = '' THEN
    RAISE EXCEPTION 'Choose the section to remove';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.school_sections WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name) THEN
    RAISE EXCEPTION 'That section is not in this class';
  END IF;

  SELECT count(*) INTO v_students FROM public.school_students
   WHERE btrim(coalesce(class_name, '')) = v_class AND btrim(coalesce(section_name, '')) = v_name;

  SELECT (SELECT count(*) FROM public.school_timetables x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
       + (SELECT count(*) FROM public.school_homework x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
       + (SELECT count(*) FROM public.school_fee_challans x
           WHERE btrim(coalesce(x.class_name, '')) = v_class AND btrim(coalesce(x.section_name, '')) = v_name)
    INTO v_others;

  IF v_students > 0 OR v_others > 0 THEN
    RAISE EXCEPTION 'That section is still used by % student(s) and % other record(s). Rename it instead, or move those records first.', v_students, v_others;
  END IF;

  DELETE FROM public.school_sections
   WHERE btrim(class_name) = v_class AND btrim(section_name) = v_name;

  RETURN jsonb_build_object('section_name', v_name, 'removed', 1);
END;
$$;

REVOKE ALL ON FUNCTION public.remove_class_section(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_class_section(text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. Saving the order the school wants, for one class
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_class_section_order(p_class text, p_names text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_class text := btrim(coalesce(p_class, ''));
  v_count integer := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only administrators can reorder sections';
  END IF;
  IF v_class = '' THEN
    RAISE EXCEPTION 'Choose a class first';
  END IF;

  UPDATE public.school_sections s
     SET sort_order = ordered.position
  FROM (
    SELECT btrim(t.name) AS name, t.position::integer AS position
    FROM unnest(coalesce(p_names, ARRAY[]::text[])) WITH ORDINALITY AS t(name, position)
  ) AS ordered
  WHERE btrim(s.class_name) = v_class AND btrim(s.section_name) = ordered.name;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('updated', v_count);
END;
$$;

REVOKE ALL ON FUNCTION public.set_class_section_order(text, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_class_section_order(text, text[]) TO authenticated;
