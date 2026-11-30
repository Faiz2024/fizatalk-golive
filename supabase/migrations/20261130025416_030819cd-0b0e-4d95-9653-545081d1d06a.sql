CREATE OR REPLACE FUNCTION public.claim_reengagement_agent_weekly(
  p_force boolean DEFAULT false,
  p_lease_seconds integer DEFAULT 900
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_today date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
  v_week_start date := v_today - (((extract(dow FROM v_today)::integer + 6) % 7));
  v_analysis_start date;
  v_analysis_end date;
  v_cycle public.reengagement_agent_cycles%ROWTYPE;
  v_existing public.reengagement_agent_cycles%ROWTYPE;
  v_state public.reengagement_agent_state%ROWTYPE;
  v_token uuid := gen_random_uuid();
  v_templates jsonb;
  v_performance jsonb;
BEGIN
  IF p_lease_seconds < 60 OR p_lease_seconds > 1800 THEN
    RETURN jsonb_build_object('claimed', false, 'reason', 'invalid_lease');
  END IF;
  PERFORM pg_advisory_xact_lock(726381);

  SELECT * INTO v_state FROM reengagement_agent_state WHERE job_key = 'weekly' FOR UPDATE;
  IF v_state.status = 'paused' THEN
    IF v_state.resume_at IS NULL OR v_state.resume_at > now() THEN
      RETURN jsonb_build_object('claimed', false, 'reason', 'paused', 'pause_reason', v_state.pause_reason, 'resume_at', v_state.resume_at);
    END IF;
    UPDATE reengagement_agent_state SET status = 'active', pause_reason = NULL, resume_at = NULL WHERE job_key = 'weekly';
  END IF;

  SELECT * INTO v_existing FROM reengagement_agent_cycles WHERE week_start = v_week_start FOR UPDATE;
  IF FOUND THEN
    IF v_existing.status = 'generating' AND v_existing.lease_expires_at > now() THEN
      RETURN jsonb_build_object('claimed', false, 'reason', 'already_running', 'cycle_id', v_existing.id, 'status', v_existing.status);
    END IF;
    IF NOT p_force OR (
      v_existing.status NOT IN ('failed', 'rejected')
      AND NOT (v_existing.status = 'generating' AND v_existing.lease_expires_at <= now())
    ) THEN
      RETURN jsonb_build_object('claimed', false, 'reason', 'already_exists', 'cycle_id', v_existing.id, 'status', v_existing.status);
    END IF;
    UPDATE reengagement_agent_cycles SET
      status = 'generating', lease_token = v_token, lease_expires_at = now() + make_interval(secs => p_lease_seconds),
      error = NULL, admin_message_id = NULL, preview_message_ids = '[]'::jsonb,
      challengers = '[]'::jsonb, champions = '[]'::jsonb, resolved_by = NULL, resolved_at = NULL
    WHERE id = v_existing.id
    RETURNING * INTO v_cycle;
  ELSE
    v_analysis_start := v_week_start - 7;
    v_analysis_end := v_week_start - 1;
    INSERT INTO reengagement_agent_cycles(
      week_start, analysis_start, analysis_end, status, lease_token, lease_expires_at
    ) VALUES (
      v_week_start, v_analysis_start, v_analysis_end, 'generating', v_token, now() + make_interval(secs => p_lease_seconds)
    ) RETURNING * INTO v_cycle;
  END IF;

  v_analysis_start := v_cycle.analysis_start;
  v_analysis_end := v_cycle.analysis_end;
  SELECT value::jsonb INTO v_templates FROM bot_settings WHERE key = 'reengage_active_templates';
  IF v_templates IS NULL OR jsonb_typeof(v_templates) <> 'array' OR jsonb_array_length(v_templates) <> 4 THEN
    UPDATE reengagement_agent_cycles SET status = 'failed', error = 'Template aktif tidak valid', lease_token = NULL, lease_expires_at = NULL WHERE id = v_cycle.id;
    RETURN jsonb_build_object('claimed', false, 'reason', 'invalid_templates');
  END IF;

  SELECT jsonb_agg(jsonb_build_object(
    'key', item.template->>'key',
    'sent', stats.sent,
    'clicks', clicks.total,
    'uniqueClicks', clicks.unique_users,
    'ctr', CASE WHEN stats.sent > 0 THEN round((clicks.unique_users::numeric * 100 / stats.sent), 2) ELSE 0 END
  ) ORDER BY item.ord)
  INTO v_performance
  FROM jsonb_array_elements(v_templates) WITH ORDINALITY AS item(template, ord)
  CROSS JOIN LATERAL (
    SELECT COALESCE(sum(s.sent_count), 0)::integer AS sent
    FROM reengagement_template_daily_stats s
    WHERE s.template_key = item.template->>'key' AND s.date BETWEEN v_analysis_start AND v_analysis_end
  ) stats
  CROSS JOIN LATERAL (
    SELECT count(*)::integer AS total, count(DISTINCT c.user_id)::integer AS unique_users
    FROM reengagement_clicks c
    WHERE c.template_key = item.template->>'key'
      AND (c.clicked_at AT TIME ZONE 'Asia/Jakarta')::date BETWEEN v_analysis_start AND v_analysis_end
  ) clicks;

  UPDATE reengagement_agent_cycles SET active_before = v_templates, performance = COALESCE(v_performance, '[]'::jsonb)
  WHERE id = v_cycle.id
  RETURNING * INTO v_cycle;

  RETURN jsonb_build_object(
    'claimed', true, 'cycle_id', v_cycle.id, 'lease_token', v_token,
    'week_start', v_cycle.week_start, 'analysis_start', v_analysis_start, 'analysis_end', v_analysis_end,
    'templates', v_templates, 'performance', COALESCE(v_performance, '[]'::jsonb)
  );
END $$;
REVOKE ALL ON FUNCTION public.claim_reengagement_agent_weekly(boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_reengagement_agent_weekly(boolean, integer) TO service_role;

CREATE OR REPLACE FUNCTION public.set_reengagement_agent_admin_message(
  p_cycle_id uuid,
  p_message_id bigint,
  p_preview_message_ids jsonb
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_rows integer;
BEGIN
  UPDATE reengagement_agent_cycles SET admin_message_id = p_message_id, preview_message_ids = COALESCE(p_preview_message_ids, '[]'::jsonb)
  WHERE id = p_cycle_id AND status = 'pending_approval';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows = 1;
END $$;
REVOKE ALL ON FUNCTION public.set_reengagement_agent_admin_message(uuid, bigint, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_reengagement_agent_admin_message(uuid, bigint, jsonb) TO service_role;