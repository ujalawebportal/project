CREATE TABLE IF NOT EXISTS public.school_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid,
  actor_name text NOT NULL DEFAULT 'Unknown user',
  actor_role text NOT NULL DEFAULT 'unknown',
  action text NOT NULL,
  category text NOT NULL DEFAULT 'system',
  entity_type text,
  entity_id uuid,
  entity_label text,
  student_id uuid,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS school_audit_logs_created_at_idx ON public.school_audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS school_audit_logs_actor_idx ON public.school_audit_logs (actor_id);
CREATE INDEX IF NOT EXISTS school_audit_logs_category_idx ON public.school_audit_logs (category);
CREATE INDEX IF NOT EXISTS school_audit_logs_action_idx ON public.school_audit_logs (action);
CREATE INDEX IF NOT EXISTS school_audit_logs_student_idx ON public.school_audit_logs (student_id);
ALTER TABLE public.school_audit_logs ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.school_audit_logs TO authenticated;
DROP POLICY IF EXISTS "audit_logs_select_admin" ON public.school_audit_logs;
CREATE POLICY "audit_logs_select_admin"
ON public.school_audit_logs FOR SELECT
TO authenticated
USING (is_admin());
CREATE OR REPLACE FUNCTION public.log_audit_event(
  p_action text,
  p_category text,
  p_entity_type text DEFAULT NULL,
  p_entity_id uuid DEFAULT NULL,
  p_entity_label text DEFAULT NULL,
  p_details jsonb DEFAULT '{}'::jsonb,
  p_student_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_id uuid := auth.uid();
  v_name text;
  v_role text;
BEGIN
  IF p_action IS NULL OR btrim(p_action) = '' THEN
    RETURN;
  END IF;
  -- The actor is read from the session, never from the caller, so an entry cannot be
  -- made to look like another person's work.
  IF v_id IS NOT NULL THEN
    SELECT up.full_name, up.role INTO v_name, v_role
    FROM user_profiles up
    WHERE up.id = v_id;
  END IF;
  INSERT INTO school_audit_logs (
    actor_id, actor_name, actor_role, action, category,
    entity_type, entity_id, entity_label, student_id, details
  ) VALUES (
    v_id,
    COALESCE(NULLIF(btrim(COALESCE(v_name, '')), ''), 'Unknown user'),
    COALESCE(v_role, 'unknown'),
    left(btrim(p_action), 160),
    left(COALESCE(NULLIF(btrim(p_category), ''), 'system'), 60),
    left(p_entity_type, 80),
    p_entity_id,
    left(p_entity_label, 240),
    p_student_id,
    COALESCE(p_details, '{}'::jsonb)
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.log_audit_event(text, text, text, uuid, text, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_audit_event(text, text, text, uuid, text, jsonb, uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.fetch_pending_approvals()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_concessions jsonb;
  v_gate_passes jsonb;
  v_live_classes jsonb;
  v_gallery jsonb;
  v_withdrawals jsonb;
  v_certificates jsonb;
  v_counts jsonb;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  SELECT COALESCE(jsonb_agg(row_to_json(c)::jsonb ORDER BY c.requested_at DESC), '[]'::jsonb)
  INTO v_concessions
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      s.fee_concession_category AS category,
      s.fee_concession_percentage,
      s.fee_concession_amount,
      s.fee_balance,
      s.concession_approved_at AS requested_at
    FROM school_students s
    WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
      AND COALESCE(btrim(s.fee_concession_category), '') <> ''
    ORDER BY s.full_name
    LIMIT 200
  ) c;
  SELECT COALESCE(jsonb_agg(row_to_json(g)::jsonb ORDER BY g.requested_at DESC), '[]'::jsonb)
  INTO v_gate_passes
  FROM (
    SELECT
      l.id,
      l.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      l.gate_pass_id,
      l.leave_date,
      l.exit_time,
      l.reason,
      l.request_mode,
      l.created_at AS requested_at
    FROM school_half_day_leaves l
    LEFT JOIN school_students s ON s.id = l.student_id
    WHERE l.approval_status = 'pending'
    ORDER BY l.created_at DESC
    LIMIT 200
  ) g;
  SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.requested_at DESC), '[]'::jsonb)
  INTO v_live_classes
  FROM (
    SELECT
      lc.id,
      lc.class_name,
      lc.section_name,
      lc.subject_name,
      lc.lesson_topic,
      lc.teacher_name,
      lc.class_date,
      lc.start_time,
      lc.duration_minutes,
      lc.mode,
      COALESCE(lc.requested_at, lc.created_at) AS requested_at
    FROM school_live_classes lc
    WHERE lc.status = 'pending'
    ORDER BY lc.created_at DESC
    LIMIT 200
  ) v;
  SELECT COALESCE(jsonb_agg(row_to_json(m)::jsonb ORDER BY m.requested_at DESC), '[]'::jsonb)
  INTO v_gallery
  FROM (
    SELECT
      gm.id,
      gm.target_type,
      gm.student_id,
      gm.student_name,
      gm.class_name,
      gm.section_name,
      gm.title,
      gm.media_type,
      gm.media_url,
      gm.uploader_name,
      gm.uploader_role,
      gm.created_at AS requested_at
    FROM school_gallery_media gm
    WHERE gm.status = 'pending'
    ORDER BY gm.created_at DESC
    LIMIT 200
  ) m;
  SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY w.requested_at DESC), '[]'::jsonb)
  INTO v_withdrawals
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      COALESCE(s.leaving_status, 'Inactive') AS leaving_status,
      s.leaving_date,
      s.leaving_reason,
      s.leaving_certificate_number,
      s.slc_serial_number,
      s.fee_balance,
      s.leaving_date::timestamptz AS requested_at
    FROM school_students s
    WHERE s.status IN ('withdrawn', 'promoted')
    ORDER BY s.leaving_date DESC NULLS LAST
    LIMIT 200
  ) w;
  SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.requested_at DESC), '[]'::jsonb)
  INTO v_certificates
  FROM (
    SELECT
      c.id,
      c.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      c.certificate_type,
      c.certificate_number,
      c.title,
      c.issued_on,
      c.issued_by,
      COALESCE(c.created_at, c.issued_on::timestamptz) AS requested_at
    FROM school_student_certificates c
    LEFT JOIN school_students s ON s.id = c.student_id
    WHERE c.approval_status = 'pending'
    ORDER BY c.created_at DESC
    LIMIT 200
  ) t;
  v_counts := jsonb_build_object(
    'concessions', jsonb_array_length(v_concessions),
    'gate_passes', jsonb_array_length(v_gate_passes),
    'live_classes', jsonb_array_length(v_live_classes),
    'gallery', jsonb_array_length(v_gallery),
    'withdrawals', jsonb_array_length(v_withdrawals),
    'certificates', jsonb_array_length(v_certificates)
  );
  RETURN jsonb_build_object(
    'counts', v_counts,
    'total',
      jsonb_array_length(v_concessions) + jsonb_array_length(v_gate_passes)
      + jsonb_array_length(v_live_classes) + jsonb_array_length(v_gallery)
      + jsonb_array_length(v_withdrawals) + jsonb_array_length(v_certificates),
    'concessions', v_concessions,
    'gate_passes', v_gate_passes,
    'live_classes', v_live_classes,
    'gallery', v_gallery,
    'withdrawals', v_withdrawals,
    'certificates', v_certificates
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.fetch_pending_approvals() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_pending_approvals() TO authenticated;
CREATE OR REPLACE FUNCTION public.fetch_audit_logs(
  p_actor_id uuid DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_category text DEFAULT NULL,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_limit integer DEFAULT 300
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_entries jsonb;
  v_people jsonb;
  v_roles jsonb;
  v_categories jsonb;
  v_total integer;
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 300), 1), 2000);
  v_search text := NULLIF(btrim(COALESCE(p_search, '')), '');
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  SELECT COALESCE(jsonb_agg(row_to_json(l)::jsonb ORDER BY l.created_at DESC), '[]'::jsonb)
  INTO v_entries
  FROM (
    SELECT
      a.id,
      a.actor_id,
      a.actor_name,
      a.actor_role,
      a.action,
      a.category,
      a.entity_type,
      a.entity_id,
      a.entity_label,
      a.student_id,
      a.details,
      a.created_at
    FROM school_audit_logs a
    WHERE (p_actor_id IS NULL OR a.actor_id = p_actor_id)
      AND (p_role IS NULL OR p_role = '' OR a.actor_role = p_role)
      AND (p_category IS NULL OR p_category = '' OR a.category = p_category)
      AND (p_from IS NULL OR a.created_at >= p_from::timestamptz)
      AND (p_to IS NULL OR a.created_at < (p_to + 1)::timestamptz)
      AND (
        v_search IS NULL
        OR a.action ILIKE '%' || v_search || '%'
        OR a.actor_name ILIKE '%' || v_search || '%'
        OR COALESCE(a.entity_label, '') ILIKE '%' || v_search || '%'
        OR COALESCE(a.details::text, '') ILIKE '%' || v_search || '%'
      )
    ORDER BY a.created_at DESC
    LIMIT v_limit
  ) l;
  SELECT COALESCE(jsonb_agg(DISTINCT jsonb_build_object('id', a.actor_id, 'name', a.actor_name)), '[]'::jsonb)
  INTO v_people
  FROM school_audit_logs a
  WHERE a.actor_id IS NOT NULL;
  SELECT COALESCE(jsonb_agg(DISTINCT a.actor_role), '[]'::jsonb) INTO v_roles FROM school_audit_logs a;
  SELECT COALESCE(jsonb_agg(DISTINCT a.category), '[]'::jsonb) INTO v_categories FROM school_audit_logs a;
  SELECT count(*)::integer INTO v_total FROM school_audit_logs;
  RETURN jsonb_build_object(
    'entries', v_entries,
    'people', v_people,
    'roles', v_roles,
    'categories', v_categories,
    'total', v_total
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.fetch_audit_logs(uuid, text, text, date, date, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_audit_logs(uuid, text, text, date, date, text, integer) TO authenticated;
CREATE OR REPLACE FUNCTION public.backup_school_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_table text;
  v_tables text[];
  v_result jsonb := '{}'::jsonb;
  v_rows jsonb;
  v_actor text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  -- Every table in the schema is read from the catalogue, so a table added later is
  -- picked up without changing this function.
  SELECT array_agg(t.table_name ORDER BY t.table_name) INTO v_tables
  FROM information_schema.tables t
  WHERE t.table_schema = 'public' AND t.table_type = 'BASE TABLE';
  IF v_tables IS NULL THEN
    RETURN jsonb_build_object('error', 'no_tables');
  END IF;
  FOREACH v_table IN ARRAY v_tables LOOP
    EXECUTE format('SELECT COALESCE(jsonb_agg(to_jsonb(row_data)), ''[]''::jsonb) FROM public.%I row_data', v_table)
      INTO v_rows;
    v_result := v_result || jsonb_build_object(v_table, COALESCE(v_rows, '[]'::jsonb));
  END LOOP;
  SELECT up.full_name INTO v_actor FROM user_profiles up WHERE up.id = auth.uid();
  RETURN jsonb_build_object(
    'generated_at', now(),
    'generated_by', COALESCE(v_actor, 'Administrator'),
    'table_count', array_length(v_tables, 1),
    'tables', v_result
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.backup_school_data() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.backup_school_data() TO authenticated;


CREATE OR REPLACE FUNCTION public.admin_reject_gate_pass(p_leave_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_student_id uuid;
  v_student_name text;
  v_gate_pass_id text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  IF p_leave_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That gate pass request could not be found.');
  END IF;
  SELECT l.approval_status, l.student_id, l.gate_pass_id, s.full_name
    INTO v_status, v_student_id, v_gate_pass_id, v_student_name
  FROM school_half_day_leaves l
  LEFT JOIN school_students s ON s.id = l.student_id
  WHERE l.id = p_leave_id;
  IF v_status IS NULL THEN
    RETURN jsonb_build_object('error', 'That gate pass request no longer exists.');
  END IF;
  IF v_status <> 'pending' THEN
    RETURN jsonb_build_object('error', 'That gate pass has already been released, so it cannot be declined.');
  END IF;
  DELETE FROM school_half_day_leaves WHERE id = p_leave_id;
  PERFORM log_audit_event(
    'gate_pass_rejected',
    'approvals',
    'half_day_leave',
    p_leave_id,
    COALESCE(v_student_name, 'Student') || ' — gate pass ' || COALESCE(v_gate_pass_id, ''),
    jsonb_build_object('gate_pass_id', v_gate_pass_id, 'decision', 'rejected'),
    v_student_id
  );
  RETURN jsonb_build_object('ok', true, 'student_name', COALESCE(v_student_name, ''));
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_reject_certificate(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_student_id uuid;
  v_student_name text;
  v_number text;
  v_title text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  IF p_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That certificate could not be found.');
  END IF;
  SELECT c.approval_status, c.student_id, c.certificate_number, c.title, s.full_name
    INTO v_status, v_student_id, v_number, v_title, v_student_name
  FROM school_student_certificates c
  LEFT JOIN school_students s ON s.id = c.student_id
  WHERE c.id = p_id;
  IF v_status IS NULL THEN
    RETURN jsonb_build_object('error', 'That certificate no longer exists.');
  END IF;
  IF v_status <> 'pending' THEN
    RETURN jsonb_build_object('error', 'That certificate has already been released to the family, so it cannot be declined.');
  END IF;
  DELETE FROM school_student_certificates WHERE id = p_id;
  PERFORM log_audit_event(
    'certificate_rejected',
    'approvals',
    'student_certificate',
    p_id,
    COALESCE(v_student_name, 'Student') || ' — ' || COALESCE(NULLIF(v_title, ''), 'certificate'),
    jsonb_build_object('certificate_number', v_number, 'decision', 'rejected'),
    v_student_id
  );
  RETURN jsonb_build_object('ok', true, 'student_name', COALESCE(v_student_name, ''));
END;
$function$;
CREATE OR REPLACE FUNCTION public.admin_confirm_withdrawal(p_student_id uuid, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_student_name text;
  v_status text;
  v_leaving_status text;
  v_slc text;
  v_certificate text;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  IF p_student_id IS NULL THEN
    RETURN jsonb_build_object('error', 'That leaving record could not be found.');
  END IF;
  SELECT s.full_name, s.status, s.leaving_status, s.slc_serial_number, s.leaving_certificate_number
    INTO v_student_name, v_status, v_leaving_status, v_slc, v_certificate
  FROM school_students s
  WHERE s.id = p_student_id;
  IF v_student_name IS NULL THEN
    RETURN jsonb_build_object('error', 'That student record no longer exists.');
  END IF;
  IF v_status NOT IN ('withdrawn', 'promoted') THEN
    RETURN jsonb_build_object('error', 'That student is on the active roll, so there is no leaving record to confirm.');
  END IF;
  PERFORM log_audit_event(
    'withdrawal_confirmed',
    'approvals',
    'student',
    p_student_id,
    v_student_name || ' — ' || COALESCE(v_leaving_status, 'leaving') || ' record reviewed',
    jsonb_build_object(
      'leaving_status', v_leaving_status,
      'slc_serial_number', v_slc,
      'leaving_certificate_number', v_certificate,
      'note', NULLIF(btrim(COALESCE(p_note, '')), ''),
      'decision', 'approved'
    ),
    p_student_id
  );
  RETURN jsonb_build_object('ok', true, 'student_name', v_student_name, 'slc_serial_number', v_slc);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.admin_reject_gate_pass(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_reject_certificate(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_confirm_withdrawal(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reject_gate_pass(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_reject_certificate(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_confirm_withdrawal(uuid, text) TO authenticated;


CREATE OR REPLACE FUNCTION public.fetch_pending_approvals()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_concessions jsonb;
  v_gate_passes jsonb;
  v_live_classes jsonb;
  v_gallery jsonb;
  v_withdrawals jsonb;
  v_certificates jsonb;
  v_counts jsonb;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  SELECT COALESCE(jsonb_agg(row_to_json(c)::jsonb ORDER BY c.requested_at DESC), '[]'::jsonb)
  INTO v_concessions
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      s.fee_concession_category AS category,
      s.fee_concession_percentage,
      s.fee_concession_amount,
      s.fee_balance,
      s.concession_approved_at AS requested_at
    FROM school_students s
    WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
      AND COALESCE(btrim(s.fee_concession_category), '') <> ''
    ORDER BY s.full_name
    LIMIT 200
  ) c;
  SELECT COALESCE(jsonb_agg(row_to_json(g)::jsonb ORDER BY g.requested_at DESC), '[]'::jsonb)
  INTO v_gate_passes
  FROM (
    SELECT
      l.id,
      l.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      l.gate_pass_id,
      l.leave_date,
      l.exit_time,
      l.reason,
      l.request_mode,
      l.created_at AS requested_at
    FROM school_half_day_leaves l
    LEFT JOIN school_students s ON s.id = l.student_id
    WHERE l.approval_status = 'pending'
    ORDER BY l.created_at DESC
    LIMIT 200
  ) g;
  SELECT COALESCE(jsonb_agg(row_to_json(v)::jsonb ORDER BY v.requested_at DESC), '[]'::jsonb)
  INTO v_live_classes
  FROM (
    SELECT
      lc.id,
      lc.class_name,
      lc.section_name,
      lc.subject_name,
      lc.lesson_topic,
      lc.teacher_name,
      lc.class_date,
      lc.start_time,
      lc.duration_minutes,
      lc.mode,
      COALESCE(lc.requested_at, lc.created_at) AS requested_at
    FROM school_live_classes lc
    WHERE lc.status = 'pending'
    ORDER BY lc.created_at DESC
    LIMIT 200
  ) v;
  SELECT COALESCE(jsonb_agg(row_to_json(m)::jsonb ORDER BY m.requested_at DESC), '[]'::jsonb)
  INTO v_gallery
  FROM (
    SELECT
      gm.id,
      gm.target_type,
      gm.student_id,
      gm.student_name,
      gm.class_name,
      gm.section_name,
      gm.title,
      gm.media_type,
      true AS has_media,
      gm.uploader_name,
      gm.uploader_role,
      gm.created_at AS requested_at
    FROM school_gallery_media gm
    WHERE gm.status = 'pending'
    ORDER BY gm.created_at DESC
    LIMIT 200
  ) m;
  SELECT COALESCE(jsonb_agg(row_to_json(w)::jsonb ORDER BY w.requested_at DESC), '[]'::jsonb)
  INTO v_withdrawals
  FROM (
    SELECT
      s.id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      COALESCE(s.leaving_status, 'Inactive') AS leaving_status,
      s.leaving_date,
      s.leaving_reason,
      s.leaving_certificate_number,
      s.slc_serial_number,
      s.fee_balance,
      s.leaving_date::timestamptz AS requested_at
    FROM school_students s
    WHERE s.status IN ('withdrawn', 'promoted')
    ORDER BY s.leaving_date DESC NULLS LAST
    LIMIT 200
  ) w;
  SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.requested_at DESC), '[]'::jsonb)
  INTO v_certificates
  FROM (
    SELECT
      c.id,
      c.student_id,
      s.full_name AS student_name,
      s.class_name,
      s.section_name,
      s.admission_number,
      c.certificate_type,
      c.certificate_number,
      c.title,
      c.issued_on,
      c.issued_by,
      COALESCE(c.created_at, c.issued_on::timestamptz) AS requested_at
    FROM school_student_certificates c
    LEFT JOIN school_students s ON s.id = c.student_id
    WHERE c.approval_status = 'pending'
    ORDER BY c.created_at DESC
    LIMIT 200
  ) t;
  v_counts := jsonb_build_object(
    'concessions', jsonb_array_length(v_concessions),
    'gate_passes', jsonb_array_length(v_gate_passes),
    'live_classes', jsonb_array_length(v_live_classes),
    'gallery', jsonb_array_length(v_gallery),
    'withdrawals', jsonb_array_length(v_withdrawals),
    'certificates', jsonb_array_length(v_certificates)
  );
  RETURN jsonb_build_object(
    'counts', v_counts,
    'total',
      jsonb_array_length(v_concessions) + jsonb_array_length(v_gate_passes)
      + jsonb_array_length(v_live_classes) + jsonb_array_length(v_gallery)
      + jsonb_array_length(v_withdrawals) + jsonb_array_length(v_certificates),
    'concessions', v_concessions,
    'gate_passes', v_gate_passes,
    'live_classes', v_live_classes,
    'gallery', v_gallery,
    'withdrawals', v_withdrawals,
    'certificates', v_certificates
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.fetch_pending_approval_counts()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_counts jsonb;
BEGIN
  IF NOT is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  v_counts := jsonb_build_object(
    'concessions', (
      SELECT count(*) FROM school_students s
      WHERE COALESCE(s.concession_approval_status, 'pending') = 'pending'
        AND COALESCE(btrim(s.fee_concession_category), '') <> ''
    ),
    'gate_passes', (SELECT count(*) FROM school_half_day_leaves WHERE approval_status = 'pending'),
    'live_classes', (SELECT count(*) FROM school_live_classes WHERE status = 'pending'),
    'gallery', (SELECT count(*) FROM school_gallery_media WHERE status = 'pending'),
    'withdrawals', (SELECT count(*) FROM school_students WHERE status IN ('withdrawn', 'promoted')),
    'certificates', (SELECT count(*) FROM school_student_certificates WHERE approval_status = 'pending')
  );
  RETURN v_counts || jsonb_build_object(
    'total',
    (v_counts ->> 'concessions')::int + (v_counts ->> 'gate_passes')::int
    + (v_counts ->> 'live_classes')::int + (v_counts ->> 'gallery')::int
    + (v_counts ->> 'withdrawals')::int + (v_counts ->> 'certificates')::int
  );
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.fetch_pending_approval_counts() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fetch_pending_approval_counts() TO authenticated;


CREATE TABLE IF NOT EXISTS public.school_fee_settings (
  id integer PRIMARY KEY DEFAULT 1,
  due_day integer NOT NULL DEFAULT 10,
  late_fine_mode text NOT NULL DEFAULT 'fixed',
  late_fine_amount numeric(12,2) NOT NULL DEFAULT 0,
  late_fine_grace_days integer NOT NULL DEFAULT 0,
  late_fine_max numeric(12,2) NOT NULL DEFAULT 0,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT school_fee_settings_single_row CHECK (id = 1),
  CONSTRAINT school_fee_settings_due_day_check CHECK (due_day BETWEEN 1 AND 28),
  CONSTRAINT school_fee_settings_mode_check CHECK (late_fine_mode IN ('fixed', 'per_day')),
  CONSTRAINT school_fee_settings_amount_check CHECK (late_fine_amount >= 0),
  CONSTRAINT school_fee_settings_grace_check CHECK (late_fine_grace_days BETWEEN 0 AND 365),
  CONSTRAINT school_fee_settings_max_check CHECK (late_fine_max >= 0)
);
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_mode text NOT NULL DEFAULT 'fixed';
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_grace_days integer NOT NULL DEFAULT 0;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS late_fine_max numeric(12,2) NOT NULL DEFAULT 0;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS updated_by uuid;
ALTER TABLE public.school_fee_settings ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();
INSERT INTO public.school_fee_settings (id, due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max)
VALUES (1, 10, 'fixed', 0, 0, 0)
ON CONFLICT (id) DO NOTHING;
ALTER TABLE public.school_fee_settings ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.school_fee_settings TO authenticated;
REVOKE DELETE ON public.school_fee_settings FROM authenticated;
REVOKE ALL ON public.school_fee_settings FROM anon;
DROP POLICY IF EXISTS fee_settings_select_staff ON public.school_fee_settings;
CREATE POLICY fee_settings_select_staff ON public.school_fee_settings
FOR SELECT TO authenticated
USING (public.is_fee_staff());
DROP POLICY IF EXISTS fee_settings_insert_admin ON public.school_fee_settings;
CREATE POLICY fee_settings_insert_admin ON public.school_fee_settings
FOR INSERT TO authenticated
WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS fee_settings_update_admin ON public.school_fee_settings;
CREATE POLICY fee_settings_update_admin ON public.school_fee_settings
FOR UPDATE TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());
CREATE OR REPLACE FUNCTION public.fee_late_fine_days_overdue(p_due_date date, p_as_of date DEFAULT NULL)
RETURNS integer
LANGUAGE sql
STABLE
SET search_path = 'public'
AS $$
  SELECT CASE
    WHEN p_due_date IS NULL THEN 0
    ELSE greatest(0, coalesce(p_as_of, CURRENT_DATE) - p_due_date)
  END;
$$;
CREATE OR REPLACE FUNCTION public.fee_late_fine_for_amount(p_overdue_amount numeric, p_days_overdue integer)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SET search_path = 'public'
AS $$
DECLARE
  v_mode text;
  v_amount numeric(12,2);
  v_grace integer;
  v_cap numeric(12,2);
  v_days integer;
  v_fine numeric(12,2);
BEGIN
  IF coalesce(p_overdue_amount, 0) <= 0 THEN
    RETURN 0;
  END IF;
  SELECT s.late_fine_mode, s.late_fine_amount, s.late_fine_grace_days, s.late_fine_max
  INTO v_mode, v_amount, v_grace, v_cap
  FROM public.school_fee_settings s
  WHERE s.id = 1;
  v_mode := coalesce(v_mode, 'fixed');
  v_amount := greatest(coalesce(v_amount, 0), 0);
  v_grace := greatest(coalesce(v_grace, 0), 0);
  v_cap := greatest(coalesce(v_cap, 0), 0);
  IF v_amount <= 0 THEN
    RETURN 0;
  END IF;
  v_days := greatest(0, coalesce(p_days_overdue, 0)) - v_grace;
  IF v_days <= 0 THEN
    RETURN 0;
  END IF;
  IF v_mode = 'per_day' THEN
    v_fine := v_amount * v_days;
    IF v_cap > 0 THEN
      v_fine := least(v_fine, v_cap);
    END IF;
  ELSE
    v_fine := v_amount;
    IF v_cap > 0 THEN
      v_fine := least(v_fine, v_cap);
    END IF;
  END IF;
  RETURN round(greatest(v_fine, 0), 2);
END;
$$;
CREATE OR REPLACE FUNCTION public.fee_late_fine_due(p_student_id uuid, p_as_of date DEFAULT NULL)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_as_of date := coalesce(p_as_of, CURRENT_DATE);
  v_total numeric(12,2) := 0;
  v_row record;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN 0;
  END IF;
  FOR v_row IN
    SELECT c.id, c.due_date, c.total, c.status,
      coalesce((
        SELECT sum(p.applied_amount)
        FROM public.school_fee_payments p
        WHERE p.challan_id = c.id AND p.voided = false
      ), 0) AS paid
    FROM public.school_fee_challans c
    WHERE c.student_id = p_student_id
  LOOP
    IF v_row.status <> 'paid' AND greatest(coalesce(v_row.total, 0) - v_row.paid, 0) > 0 THEN
      v_total := v_total + public.fee_late_fine_for_amount(
        greatest(coalesce(v_row.total, 0) - v_row.paid, 0),
        public.fee_late_fine_days_overdue(v_row.due_date, v_as_of)
      );
    END IF;
  END LOOP;
  RETURN round(greatest(v_total, 0), 2);
END;
$$;
CREATE OR REPLACE FUNCTION public.fee_monthly_voucher_preview(
  p_month text,
  p_due_date date DEFAULT NULL,
  p_class_name text DEFAULT NULL,
  p_section_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_prev_month text;
  v_due date;
  v_due_day integer;
  v_rows jsonb;
  v_students integer := 0;
  v_no_structure integer := 0;
  v_arrears_total numeric(12,2) := 0;
  v_billed_total numeric(12,2) := 0;
  v_fine_total numeric(12,2) := 0;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;
  SELECT coalesce(s.due_day, 10) INTO v_due_day FROM public.school_fee_settings s WHERE s.id = 1;
  v_due_day := coalesce(v_due_day, 10);
  v_due := coalesce(p_due_date, (to_date(v_month || '-01', 'YYYY-MM-DD') + (v_due_day - 1) * INTERVAL '1 day')::date);
  v_prev_month := to_char((to_date(v_month || '-01', 'YYYY-MM-DD') - INTERVAL '1 month')::date, 'YYYY-MM');
  WITH roster AS (
    SELECT s.*
    FROM public.school_students s
    WHERE s.status = 'active'
      AND (p_class_name IS NULL OR btrim(p_class_name) = '' OR s.class_name = p_class_name)
      AND (p_section_name IS NULL OR btrim(p_section_name) = '' OR s.section_name = p_section_name)
  ),
  rows AS (
    SELECT
      r.id AS student_id,
      r.full_name AS student_name,
      r.admission_number,
      r.class_name,
      r.section_name,
      f.class_name AS structure_class,
      greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0) AS tuition_fee,
      greatest(coalesce(f.admission_misc, 0), 0) AS admission_misc,
      greatest(coalesce(f.exam_lab, 0), 0) AS exam_lab,
      greatest(coalesce(f.transport, 0), 0) AS transport,
      -- An approved concession only. A concession still waiting for the principal does not
      -- reduce the bill until it is approved, exactly as the rest of the fee screens behave.
      CASE
        WHEN coalesce(r.concession_approval_status, 'approved') = 'approved'
          THEN least(
            greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0),
            greatest(coalesce(r.fee_concession_amount, 0), 0)
              + CASE
                  WHEN coalesce(r.fee_concession_amount, 0) > 0 THEN 0
                  ELSE (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
                        * greatest(coalesce(r.fee_concession_percentage, 0), 0)) / 100
                END
          )
        ELSE 0
      END AS concession_amount,
      -- The brother/sister percentage stored on the record. The office can change a
      -- student's own record, and this way the tool and the record never disagree.
      CASE
        WHEN coalesce(r.sibling_discount_percentage, 0) > 0
          THEN least(
            greatest(0, greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
              - CASE
                  WHEN coalesce(r.concession_approval_status, 'approved') = 'approved'
                    THEN least(
                      greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0),
                      greatest(coalesce(r.fee_concession_amount, 0), 0)
                        + CASE
                            WHEN coalesce(r.fee_concession_amount, 0) > 0 THEN 0
                            ELSE (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
                                  * greatest(coalesce(r.fee_concession_percentage, 0), 0)) / 100
                          END
                    )
                  ELSE 0
                END),
            (greatest(coalesce(nullif(r.tuition_fee, 0), f.tuition_fee, 0), 0)
              * least(greatest(coalesce(r.sibling_discount_percentage, 0), 0), 100)) / 100
          )
        ELSE 0
      END AS sibling_discount,
      r.fee_balance,
      r.fee_opening_balance,
      coalesce((
        SELECT sum(a.amount) FROM public.school_fee_adjustments a WHERE a.student_id = r.id
      ), 0) AS adjustments_total,
      coalesce((
        SELECT sum(CASE WHEN c.status = 'paid' THEN 0 ELSE greatest(coalesce(c.total, 0), 0) END)
        FROM public.school_fee_challans c WHERE c.student_id = r.id
      ), 0) AS unpaid_challan_total,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.student_id = r.id AND p.voided = false AND p.challan_id IS NOT NULL
      ), 0) AS paid_total,
      coalesce((
        SELECT sum(CASE WHEN c.status = 'paid' THEN 0 ELSE greatest(coalesce(c.total, 0), 0) END)
        FROM public.school_fee_challans c WHERE c.student_id = r.id AND c.month = v_month
      ), 0) AS month_unpaid_total,
      cur.id AS existing_id,
      cur.status AS existing_status,
      cur.total AS existing_total,
      prev.due_date AS previous_due_date,
      prev.status AS previous_status,
      prev.total AS previous_total,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.challan_id = prev.id AND p.voided = false
      ), 0) AS previous_paid
    FROM roster r
    LEFT JOIN public.school_fee_structures f ON f.class_name = r.class_name
    LEFT JOIN public.school_fee_challans cur ON cur.student_id = r.id AND cur.month = v_month
    LEFT JOIN LATERAL (
      SELECT c.id, c.due_date, c.status, c.total
      FROM public.school_fee_challans c
      WHERE c.student_id = r.id AND c.month < v_month
      ORDER BY c.month DESC
      LIMIT 1
    ) prev ON true
  ),
  computed AS (
    SELECT
      x.*,
      -- What the student owes overall, worked out the same way the balance trigger does.
      greatest(0,
        coalesce(x.fee_opening_balance, 0)
        + x.unpaid_challan_total
        - x.paid_total
        + x.adjustments_total
      ) AS owed_overall,
      CASE
        WHEN coalesce(x.previous_status, '') <> 'paid'
          AND greatest(coalesce(x.previous_total, 0) - x.previous_paid, 0) > 0
          THEN public.fee_late_fine_for_amount(
            greatest(coalesce(x.previous_total, 0) - x.previous_paid, 0),
            public.fee_late_fine_days_overdue(x.previous_due_date, v_due)
          )
        ELSE 0
      END AS fine
    FROM rows x
  ),
  final AS (
    SELECT
      c.student_id,
      c.student_name,
      c.admission_number,
      c.class_name,
      c.section_name,
      (c.structure_class IS NOT NULL) AS has_structure,
      c.tuition_fee,
      c.admission_misc,
      c.exam_lab,
      c.transport,
      c.concession_amount,
      c.sibling_discount,
      c.fine,
      -- Arrears is what is owed overall less what this month's own voucher still owes.
      greatest(0, c.owed_overall - greatest(coalesce(c.month_unpaid_total, 0), 0)) AS arrears,
      greatest(0,
        c.tuition_fee + c.admission_misc + c.exam_lab + c.transport
        + greatest(0, c.owed_overall - greatest(coalesce(c.month_unpaid_total, 0), 0))
        + c.fine
        - (c.concession_amount + c.sibling_discount)
      ) AS total,
      (c.existing_id IS NOT NULL) AS existing,
      c.existing_status,
      c.existing_total
    FROM computed c
  )
  SELECT
    coalesce(jsonb_agg(jsonb_build_object(
      'student_id', f.student_id,
      'student_name', f.student_name,
      'admission_number', f.admission_number,
      'class_name', f.class_name,
      'section_name', f.section_name,
      'has_structure', f.has_structure,
      'tuition_fee', f.tuition_fee,
      'admission_misc', f.admission_misc,
      'exam_lab', f.exam_lab,
      'transport', f.transport,
      'concession', f.concession_amount,
      'sibling_discount', f.sibling_discount,
      'arrears', f.arrears,
      'late_fine', f.fine,
      'total', f.total,
      'existing', f.existing,
      'existing_status', f.existing_status,
      'existing_total', f.existing_total
    ) ORDER BY f.class_name, f.section_name, f.student_name), '[]'::jsonb),
    count(*)::integer,
    count(*) FILTER (WHERE f.has_structure = false)::integer,
    coalesce(sum(f.arrears), 0),
    coalesce(sum(CASE WHEN f.has_structure THEN f.total ELSE 0 END), 0),
    coalesce(sum(CASE WHEN f.has_structure THEN f.fine ELSE 0 END), 0)
  INTO v_rows, v_students, v_no_structure, v_arrears_total, v_billed_total, v_fine_total
  FROM final f;
  RETURN jsonb_build_object(
    'month', v_month,
    'due_date', v_due,
    'rows', coalesce(v_rows, '[]'::jsonb),
    'counts', jsonb_build_object(
      'students', coalesce(v_students, 0),
      'missing_structure', coalesce(v_no_structure, 0)
    ),
    'totals', jsonb_build_object(
      'arrears', coalesce(v_arrears_total, 0),
      'billed', coalesce(v_billed_total, 0),
      'late_fine', coalesce(v_fine_total, 0)
    )
  );
END;
$$;
CREATE OR REPLACE FUNCTION public.generate_monthly_fee_vouchers(
  p_month text,
  p_due_date date DEFAULT NULL,
  p_class_name text DEFAULT NULL,
  p_section_name text DEFAULT NULL,
  p_include_fines boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_due date;
  v_due_day integer;
  v_actor uuid := auth.uid();
  v_rows jsonb;
  v_row jsonb;
  v_created integer := 0;
  v_updated integer := 0;
  v_skipped_paid integer := 0;
  v_skipped_structure integer := 0;
  v_billed numeric(12,2) := 0;
  v_arrears numeric(12,2) := 0;
  v_fines numeric(12,2) := 0;
  v_challan_id uuid;
  v_month_label text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;
  SELECT coalesce(s.due_day, 10) INTO v_due_day FROM public.school_fee_settings s WHERE s.id = 1;
  v_due_day := coalesce(v_due_day, 10);
  v_due := coalesce(p_due_date, (to_date(v_month || '-01', 'YYYY-MM-DD') + (v_due_day - 1) * INTERVAL '1 day')::date);
  v_rows := public.fee_monthly_voucher_preview(v_month, v_due, p_class_name, p_section_name);
  IF v_rows ? 'error' THEN
    RETURN v_rows;
  END IF;
  FOR v_row IN SELECT jsonb_array_elements(v_rows -> 'rows') LOOP
    IF coalesce((v_row ->> 'has_structure')::boolean, false) = false THEN
      v_skipped_structure := v_skipped_structure + 1;
      CONTINUE;
    END IF;
    IF coalesce(v_row ->> 'existing_status', '') = 'paid' THEN
      v_skipped_paid := v_skipped_paid + 1;
      CONTINUE;
    END IF;
    IF coalesce(v_row ->> 'existing', 'false')::boolean THEN
      v_challan_id := NULL;
      UPDATE public.school_fee_challans c
      SET
        student_name = v_row ->> 'student_name',
        class_name = v_row ->> 'class_name',
        section_name = v_row ->> 'section_name',
        due_date = v_due,
        tuition_fee = (v_row ->> 'tuition_fee')::numeric,
        admission_misc = (v_row ->> 'admission_misc')::numeric,
        exam_lab = (v_row ->> 'exam_lab')::numeric,
        transport = (v_row ->> 'transport')::numeric,
        arrears = (v_row ->> 'arrears')::numeric,
        concession = ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        late_fine = CASE WHEN coalesce(p_include_fines, true)
          THEN (v_row ->> 'late_fine')::numeric
          ELSE c.late_fine END,
        total = (v_row ->> 'total')::numeric
      WHERE c.student_id = (v_row ->> 'student_id')::uuid
        AND c.month = v_month
      RETURNING c.id INTO v_challan_id;
      v_updated := v_updated + 1;
    ELSE
      INSERT INTO public.school_fee_challans (
        student_id, student_name, class_name, section_name, month, due_date,
        tuition_fee, admission_misc, exam_lab, transport, arrears, concession, late_fine,
        total, status, created_by
      ) VALUES (
        (v_row ->> 'student_id')::uuid,
        v_row ->> 'student_name',
        v_row ->> 'class_name',
        v_row ->> 'section_name',
        v_month,
        v_due,
        (v_row ->> 'tuition_fee')::numeric,
        (v_row ->> 'admission_misc')::numeric,
        (v_row ->> 'exam_lab')::numeric,
        (v_row ->> 'transport')::numeric,
        (v_row ->> 'arrears')::numeric,
        ((v_row ->> 'concession')::numeric + (v_row ->> 'sibling_discount')::numeric),
        CASE WHEN coalesce(p_include_fines, true) THEN (v_row ->> 'late_fine')::numeric ELSE 0 END,
        (v_row ->> 'total')::numeric,
        'unpaid',
        v_actor
      )
      RETURNING id INTO v_challan_id;
      v_created := v_created + 1;
    END IF;
    v_billed := v_billed + (v_row ->> 'total')::numeric;
    v_arrears := v_arrears + (v_row ->> 'arrears')::numeric;
    v_fines := v_fines + (v_row ->> 'late_fine')::numeric;
  END LOOP;
  v_month_label := trim(to_char(to_date(v_month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
  PERFORM public.log_audit_event(
    'fee_monthly_vouchers_generated',
    'fees',
    'fee_challan_batch',
    NULL,
    'Monthly vouchers — ' || v_month_label,
    jsonb_build_object(
      'month', v_month,
      'due_date', v_due,
      'class_name', nullif(btrim(coalesce(p_class_name, '')), ''),
      'section_name', nullif(btrim(coalesce(p_section_name, '')), ''),
      'include_fines', coalesce(p_include_fines, true),
      'created', v_created,
      'refreshed', v_updated,
      'skipped_paid', v_skipped_paid,
      'skipped_no_structure', v_skipped_structure,
      'total_billed', v_billed,
      'total_arrears', v_arrears,
      'total_late_fines', v_fines
    ),
    NULL
  );
  RETURN jsonb_build_object(
    'month', v_month,
    'due_date', v_due,
    'created', v_created,
    'refreshed', v_updated,
    'skipped_paid', v_skipped_paid,
    'skipped_no_structure', v_skipped_structure,
    'total_billed', v_billed,
    'total_arrears', v_arrears,
    'total_late_fines', v_fines
  );
END;
$$;
CREATE OR REPLACE FUNCTION public.apply_late_fee_fines(
  p_month text,
  p_as_of date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_month text := nullif(btrim(coalesce(p_month, '')), '');
  v_as_of date := coalesce(p_as_of, CURRENT_DATE);
  v_row record;
  v_expected numeric(12,2);
  v_delta numeric(12,2);
  v_changed integer := 0;
  v_added numeric(12,2) := 0;
  v_standing numeric(12,2) := 0;
  v_month_label text;
BEGIN
  IF NOT public.is_fee_staff() THEN
    RETURN jsonb_build_object('error', 'not_authorized');
  END IF;
  IF v_month IS NULL OR v_month !~ '^[0-9]{4}-[0-9]{2}$' THEN
    RETURN jsonb_build_object('error', 'bad_month');
  END IF;
  FOR v_row IN
    SELECT
      c.id, c.student_name, c.due_date, c.total, c.late_fine, c.status,
      coalesce((
        SELECT sum(p.applied_amount) FROM public.school_fee_payments p
        WHERE p.challan_id = c.id AND p.voided = false
      ), 0) AS paid
    FROM public.school_fee_challans c
    WHERE c.month = v_month
    ORDER BY c.student_name
  LOOP
    IF v_row.status = 'paid' THEN
      v_expected := 0;
    ELSE
      v_expected := public.fee_late_fine_for_amount(
        greatest(coalesce(v_row.total, 0) - v_row.paid, 0),
        public.fee_late_fine_days_overdue(v_row.due_date, v_as_of)
      );
    END IF;
    v_delta := v_expected - coalesce(v_row.late_fine, 0);
    IF v_delta <> 0 THEN
      UPDATE public.school_fee_challans
      SET late_fine = v_expected,
          total = greatest(0, coalesce(total, 0) + v_delta)
      WHERE id = v_row.id;
      v_changed := v_changed + 1;
      v_added := v_added + v_delta;
    END IF;
    v_standing := v_standing + v_expected;
  END LOOP;
  v_month_label := trim(to_char(to_date(v_month || '-01', 'YYYY-MM-DD'), 'FMMonth YYYY'));
  PERFORM public.log_audit_event(
    'fee_late_fines_applied',
    'fees',
    'fee_challan_batch',
    NULL,
    'Late fines — ' || v_month_label,
    jsonb_build_object(
      'month', v_month,
      'as_of', v_as_of,
      'vouchers_changed', v_changed,
      'amount_added', v_added,
      'fines_standing', v_standing
    ),
    NULL
  );
  RETURN jsonb_build_object(
    'month', v_month,
    'as_of', v_as_of,
    'vouchers_changed', v_changed,
    'amount_added', v_added,
    'fines_standing', v_standing
  );
END;
$$;
CREATE OR REPLACE FUNCTION public.save_fee_billing_settings(
  p_due_day integer,
  p_late_fine_mode text,
  p_late_fine_amount numeric,
  p_late_fine_grace_days integer DEFAULT 0,
  p_late_fine_max numeric DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'public'
AS $$
DECLARE
  v_mode text := lower(btrim(coalesce(p_late_fine_mode, 'fixed')));
  v_due_day integer := coalesce(p_due_day, 10);
  v_amount numeric(12,2) := greatest(coalesce(p_late_fine_amount, 0), 0);
  v_grace integer := greatest(coalesce(p_late_fine_grace_days, 0), 0);
  v_max numeric(12,2) := greatest(coalesce(p_late_fine_max, 0), 0);
  v_actor uuid := auth.uid();
BEGIN
  IF NOT public.is_admin() THEN
    RETURN jsonb_build_object('error', 'not_admin');
  END IF;
  IF v_due_day < 1 OR v_due_day > 28 THEN
    RETURN jsonb_build_object('error', 'bad_due_day');
  END IF;
  IF v_mode NOT IN ('fixed', 'per_day') THEN
    RETURN jsonb_build_object('error', 'bad_mode');
  END IF;
  IF v_amount > 1000000 OR v_max > 1000000 THEN
    RETURN jsonb_build_object('error', 'amount_too_large');
  END IF;
  IF v_grace > 365 THEN
    RETURN jsonb_build_object('error', 'bad_grace');
  END IF;
  INSERT INTO public.school_fee_settings (id, due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max, updated_by, updated_at)
  VALUES (1, v_due_day, v_mode, v_amount, v_grace, v_max, v_actor, now())
  ON CONFLICT (id) DO UPDATE
  SET due_day = EXCLUDED.due_day,
      late_fine_mode = EXCLUDED.late_fine_mode,
      late_fine_amount = EXCLUDED.late_fine_amount,
      late_fine_grace_days = EXCLUDED.late_fine_grace_days,
      late_fine_max = EXCLUDED.late_fine_max,
      updated_by = EXCLUDED.updated_by,
      updated_at = now();
  PERFORM public.log_audit_event(
    'fee_billing_settings_saved',
    'fees',
    'fee_settings',
    NULL,
    'Due day ' || v_due_day || ' · ' || v_mode || ' ' || to_char(v_amount, 'FM999,999,999'),
    jsonb_build_object(
      'due_day', v_due_day,
      'late_fine_mode', v_mode,
      'late_fine_amount', v_amount,
      'late_fine_grace_days', v_grace,
      'late_fine_max', v_max
    ),
    NULL
  );
  RETURN jsonb_build_object(
    'due_day', v_due_day,
    'late_fine_mode', v_mode,
    'late_fine_amount', v_amount,
    'late_fine_grace_days', v_grace,
    'late_fine_max', v_max
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_days_overdue(date, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_for_amount(numeric, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_late_fine_due(uuid, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.fee_monthly_voucher_preview(text, date, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.generate_monthly_fee_vouchers(text, date, text, text, boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.apply_late_fee_fines(text, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.save_fee_billing_settings(integer, text, numeric, integer, numeric) TO service_role;
