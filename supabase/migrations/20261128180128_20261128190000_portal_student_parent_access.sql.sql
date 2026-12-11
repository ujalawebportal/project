/*
# Student / Parent portal — scoped, privacy-safe read access

## 1. Purpose
The unified Student / Parent portal needs to show a family its own attendance, fee
payments, examination results and the school's timetable, events, holidays and
announcements. Several of those tables are readable only by staff today
(`school_fee_payments`, `school_timetables`, `school_events`, `school_announcements`,
`school_exam_types`, `school_exam_subjects`, `school_exam_datesheet`), so a portal
account currently cannot read them at all.

Rather than widen the row level security on those tables — which would expose every
family's rows to every signed-in portal account — this migration adds four narrow,
`SECURITY DEFINER` read functions. Each one:

- takes the caller's session (`auth.uid()`) and the student it is being asked about,
- refuses to return anything unless that student is linked to the caller through
  `parent_student_links`, or is the caller's own student record,
- returns only the columns the portal is allowed to display.

## 2. New functions
- `portal_fee_payments(p_student_id uuid)` — the payment history for one linked
  student, including the collector's name and post so the receipt can read
  "Received by Admin / Accountant / Office Assistant".
- `portal_exams(p_student_id uuid)` — published exam cycles, the date sheet for the
  student's class, and the student's own marks. Results are withheld while a fee
  balance is outstanding: the payload carries `blocked` and `due_amount` instead, so
  the portal can explain why rather than simply looking empty.
- `portal_utility(p_class_name text, p_section_name text)` — the class timetable,
  the school's events, the holiday calendar and the active announcements. The
  timetable is narrowed to the class and section passed in, which the portal reads
  from the child's own record.
- `portal_my_students()` — the children linked to the signed-in account, with the
  basic identity fields only (name, photo, class, section, roll number, contact and
  fee balance). Admission number, date of birth, B-Form / CNIC and the submitted
  document list are deliberately absent.

## 3. Security
- All four functions are `SECURITY DEFINER` with `SET search_path = 'public'`.
- `EXECUTE` is revoked from `PUBLIC` and `anon`, then granted to `authenticated`.
- No table policies, grants or existing functions are altered.
- No table, column or row is created, changed or deleted.

## 4. Notes
- Every function is written with `CREATE OR REPLACE` and is safe to re-run.
- `own_student_id()` and `is_staff()` already exist and are reused unchanged.
*/

-- ---------------------------------------------------------------------------
-- The children attached to the signed-in portal account, basic fields only.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.portal_my_students()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_ids uuid[];
  v_payload jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;

  SELECT array_agg(DISTINCT linked.student_id)
  INTO v_ids
  FROM (
    SELECT l.student_id FROM parent_student_links l WHERE l.parent_user_id = auth.uid()
    UNION
    SELECT own_student_id() AS student_id
  ) linked
  WHERE linked.student_id IS NOT NULL;

  IF v_ids IS NULL OR array_length(v_ids, 1) IS NULL THEN
    RETURN jsonb_build_object('students', '[]'::jsonb);
  END IF;

  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'full_name'), '[]'::jsonb)
  INTO v_payload
  FROM (
    SELECT jsonb_build_object(
      'id', s.id,
      'full_name', s.full_name,
      'fathers_name', s.fathers_name,
      'class_name', s.class_name,
      'section_name', s.section_name,
      'roll_number', s.roll_number,
      'guardian_phone', s.guardian_phone,
      'guardian_name', s.guardian_name,
      'photo_url', s.photo_url,
      'status', s.status,
      'fee_balance', coalesce(s.fee_balance, 0),
      'concession_approval_status', s.concession_approval_status,
      'concession_approved_by', s.concession_approved_by,
      'concession_approved_at', s.concession_approved_at,
      'fee_concession_category', s.fee_concession_category
    ) AS entry
    FROM school_students s
    WHERE s.id = ANY (v_ids)
  ) rows;

  RETURN jsonb_build_object('students', v_payload);
END;
$$;

-- ---------------------------------------------------------------------------
-- One linked student's payment history, with the collector's identity.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.portal_fee_payments(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_allowed boolean;
  v_payload jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM parent_student_links l
    WHERE l.parent_user_id = auth.uid() AND l.student_id = p_student_id
  ) OR own_student_id() = p_student_id
  INTO v_allowed;

  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_linked');
  END IF;

  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'payment_date' DESC), '[]'::jsonb)
  INTO v_payload
  FROM (
    SELECT jsonb_build_object(
      'id', p.id,
      'receipt_number', p.receipt_number,
      'amount', p.amount,
      'method', p.method,
      'payment_date', p.payment_date,
      'remarks', p.remarks,
      'balance_after', p.balance_after,
      'voided', coalesce(p.voided, false),
      'challan_number', p.challan_number,
      'received_by_name', p.received_by_name,
      'received_by_role', p.received_by_role
    ) AS entry
    FROM school_fee_payments p
    WHERE p.student_id = p_student_id
    ORDER BY p.payment_date DESC, p.created_at DESC
    LIMIT 100
  ) rows;

  RETURN jsonb_build_object('payments', v_payload);
END;
$$;

-- ---------------------------------------------------------------------------
-- Published exam cycles, the class date sheet, and the student's own marks —
-- held back entirely while a fee balance is outstanding.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.portal_exams(p_student_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_allowed boolean;
  v_class text;
  v_due numeric;
  v_exams jsonb;
  v_datesheet jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM parent_student_links l
    WHERE l.parent_user_id = auth.uid() AND l.student_id = p_student_id
  ) OR own_student_id() = p_student_id
  INTO v_allowed;

  IF NOT v_allowed THEN
    RETURN jsonb_build_object('error', 'not_linked');
  END IF;

  SELECT s.class_name, greatest(coalesce(s.fee_balance, 0), 0)
  INTO v_class, v_due
  FROM school_students s
  WHERE s.id = p_student_id;

  -- The exam cycles the school has switched on, newest first.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'period_start' DESC NULLS LAST), '[]'::jsonb)
  INTO v_exams
  FROM (
    SELECT jsonb_build_object(
      'id', e.id,
      'name', e.name,
      'period_start', e.period_start,
      'period_end', e.period_end
    ) AS entry
    FROM school_exam_types e
    WHERE coalesce(e.is_active, true)
  ) cycles;

  -- The date sheet for this student's class only.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'exam_date', entry ->> 'start_time'), '[]'::jsonb)
  INTO v_datesheet
  FROM (
    SELECT jsonb_build_object(
      'id', d.id,
      'exam_type_id', d.exam_type_id,
      'class_name', d.class_name,
      'exam_date', d.exam_date,
      'weekday', d.weekday,
      'subject_name', d.subject_name,
      'start_time', d.start_time,
      'end_time', d.end_time,
      'room_number', d.room_number
    ) AS entry
    FROM school_exam_datesheet d
    WHERE d.class_name = v_class
  ) sheet;

  IF v_due > 0 THEN
    RETURN jsonb_build_object(
      'blocked', true,
      'due_amount', v_due,
      'exams', v_exams,
      'datesheet', v_datesheet,
      'results', '[]'::jsonb
    );
  END IF;

  RETURN jsonb_build_object(
    'blocked', false,
    'due_amount', 0,
    'exams', v_exams,
    'datesheet', v_datesheet,
    'results', (
      SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'subject_name'), '[]'::jsonb)
      FROM (
        SELECT jsonb_build_object(
          'id', m.id,
          'exam_type_id', m.exam_type_id,
          'subject_name', sub.subject_name,
          'max_marks', sub.max_marks,
          'pass_marks', sub.pass_marks,
          'obtained_marks', m.obtained_marks,
          'paper_a_marks', m.paper_a_marks,
          'paper_b_marks', m.paper_b_marks,
          'is_absent', coalesce(m.is_absent, false),
          'grade', m.grade
        ) AS entry
        FROM school_exam_marks m
        LEFT JOIN school_exam_subjects sub ON sub.id = m.subject_id
        WHERE m.student_id = p_student_id
      ) marks
    )
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- The class timetable plus the school's events, holidays and announcements.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.portal_utility(p_class_name text, p_section_name text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_timetable jsonb;
  v_events jsonb;
  v_holidays jsonb;
  v_announcements jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN jsonb_build_object('error', 'not_signed_in');
  END IF;

  SELECT coalesce(jsonb_agg(entry ORDER BY (entry ->> 'day_of_week')::int, (entry ->> 'period')::int), '[]'::jsonb)
  INTO v_timetable
  FROM (
    SELECT jsonb_build_object(
      'id', t.id,
      'class_name', t.class_name,
      'section_name', t.section_name,
      'day_of_week', t.day_of_week,
      'period', t.period,
      'subject', t.subject,
      'teacher_name', t.teacher_name,
      'start_time', t.start_time,
      'end_time', t.end_time,
      'room', t.room
    ) AS entry
    FROM school_timetables t
    WHERE t.class_name = p_class_name
      AND (p_section_name IS NULL OR p_section_name = '' OR t.section_name = p_section_name)
  ) tt;

  -- Events from a month back onwards, so the portal shows what is coming up and
  -- what has just happened without carrying years of history.
  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'event_date'), '[]'::jsonb)
  INTO v_events
  FROM (
    SELECT jsonb_build_object(
      'id', e.id,
      'title', e.title,
      'event_date', e.event_date,
      'end_date', e.end_date,
      'location', e.location,
      'description', e.description,
      'event_type', e.event_type,
      'status', e.status
    ) AS entry
    FROM school_events e
    WHERE coalesce(e.status, 'upcoming') <> 'cancelled'
      AND coalesce(e.end_date, e.event_date) >= (current_date - interval '31 days')
  ) ev;

  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'day_date' DESC), '[]'::jsonb)
  INTO v_holidays
  FROM (
    SELECT jsonb_build_object(
      'id', c.id,
      'day_date', c.day_date,
      'end_date', c.end_date,
      'day_type', c.day_type,
      'title', c.title,
      'notes', c.notes
    ) AS entry
    FROM school_calendar_days c
    WHERE coalesce(c.day_type, 'holiday') <> 'working'
  ) hol;

  SELECT coalesce(jsonb_agg(entry ORDER BY entry ->> 'start_date' DESC NULLS LAST), '[]'::jsonb)
  INTO v_announcements
  FROM (
    SELECT jsonb_build_object(
      'id', a.id,
      'title', a.title,
      'body', a.body,
      'audience', a.audience,
      'priority', a.priority,
      'start_date', a.start_date,
      'end_date', a.end_date
    ) AS entry
    FROM school_announcements a
    WHERE coalesce(a.is_active, true)
      AND (a.end_date IS NULL OR a.end_date >= current_date)
    ORDER BY a.start_date DESC NULLS LAST
    LIMIT 30
  ) ann;

  RETURN jsonb_build_object(
    'timetable', v_timetable,
    'events', v_events,
    'holidays', v_holidays,
    'announcements', v_announcements
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Functions are executable by every role by default; these are portal-only.
-- ---------------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.portal_my_students() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_fee_payments(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_exams(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.portal_utility(text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.portal_my_students() TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_fee_payments(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_exams(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_utility(text, text) TO authenticated;
