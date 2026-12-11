/*
# Admin Approval Centre — lighter payloads

1. Why this migration exists
The first version of `fetch_pending_approvals()` returned the stored media file for every
photo or video waiting for approval. Those files are held in the row itself and can be
several megabytes each, so a queue of a few hundred items would have pushed a very large
amount of data into the browser every time the administrator opened the dashboard or the
approval screen. This migration stops that before the screen is ever used.

2. Modified Functions
- `fetch_pending_approvals()` — now returns `media_type` and a simple `has_media` flag for
  gallery items instead of the stored file itself. Every other field is unchanged, so the
  decision screen can still show who shared what, for which student or class, and when.
  The picture or video itself stays available on the Media Approvals screen, where the
  administrator can look at it before deciding.
- `fetch_pending_approval_counts()` — new, administrator only. Returns only the six
  waiting totals plus the overall total, with no lists. The dashboard summary uses this
  function, so opening the dashboard costs a handful of counts rather than six full lists.

3. Security
- Both functions are `SECURITY DEFINER` with a pinned `search_path`.
- Both check `is_admin()` first and return `{"error":"not_admin"}` rather than raising.
- EXECUTE is revoked from PUBLIC and anon and granted to authenticated only.

4. Notes
- No table, column or row is changed. Nothing is dropped. Safe to re-run.
*/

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
