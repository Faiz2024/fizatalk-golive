CREATE TABLE public.reengagement_template_daily_stats (
  date date NOT NULL,
  template_key text NOT NULL,
  sent_count integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (date, template_key)
);
GRANT ALL ON public.reengagement_template_daily_stats TO service_role;
ALTER TABLE public.reengagement_template_daily_stats ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.reengagement_agent_cycles (
  id uuid NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  week_start date NOT NULL UNIQUE,
  analysis_start date NOT NULL,
  analysis_end date NOT NULL,
  status text NOT NULL DEFAULT 'generating',
  performance jsonb NOT NULL DEFAULT '[]'::jsonb,
  active_before jsonb NOT NULL DEFAULT '[]'::jsonb,
  champions jsonb NOT NULL DEFAULT '[]'::jsonb,
  challengers jsonb NOT NULL DEFAULT '[]'::jsonb,
  lease_token uuid,
  lease_expires_at timestamptz,
  admin_message_id bigint,
  preview_message_ids jsonb NOT NULL DEFAULT '[]'::jsonb,
  error text,
  resolved_by bigint,
  resolved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT ALL ON public.reengagement_agent_cycles TO service_role;
ALTER TABLE public.reengagement_agent_cycles ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.reengagement_agent_state (
  job_key text PRIMARY KEY,
  status text NOT NULL DEFAULT 'active',
  pause_reason text,
  resume_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT ALL ON public.reengagement_agent_state TO service_role;
ALTER TABLE public.reengagement_agent_state ENABLE ROW LEVEL SECURITY;

CREATE INDEX idx_reengagement_clicks_template_week
  ON public.reengagement_clicks (template_key, clicked_at, user_id);

CREATE OR REPLACE FUNCTION public.set_reengagement_updated_at()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END $$;

CREATE TRIGGER touch_reengagement_template_stats_updated_at
BEFORE UPDATE ON public.reengagement_template_daily_stats
FOR EACH ROW EXECUTE FUNCTION public.set_reengagement_updated_at();
CREATE TRIGGER touch_reengagement_agent_cycles_updated_at
BEFORE UPDATE ON public.reengagement_agent_cycles
FOR EACH ROW EXECUTE FUNCTION public.set_reengagement_updated_at();
CREATE TRIGGER touch_reengagement_agent_state_updated_at
BEFORE UPDATE ON public.reengagement_agent_state
FOR EACH ROW EXECUTE FUNCTION public.set_reengagement_updated_at();

INSERT INTO public.reengagement_agent_state(job_key, status)
VALUES ('weekly', 'active')
ON CONFLICT (job_key) DO NOTHING;

INSERT INTO public.bot_settings(key, value, updated_at)
SELECT 'reengage_active_templates', jsonb_build_array(
  jsonb_build_object(
    'key', 'cute_pleading_cat',
    'text', 'Sayang!!! 🥺' || E'\n\n' || 'Kangen deh, udah lama kita gak chatan bareng... Kamu kemana aja sih? 🥺👉👈' || E'\n\n' || 'Yuk cari teman ngobrol atau partner seru baru sekarang! Banyak yang nyariin kamu lho...',
    'buttonText', 'Temui Dia Kembali 🥺',
    'fileId', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_file_id_cute_pleading_cat'), ''),
    'imageUrl', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_url_cute_pleading_cat'), 'https://images.unsplash.com/photo-1514888286974-6c03e2ca1dba?w=800')
  ),
  jsonb_build_object(
    'key', 'mysterious_gift_box',
    'text', 'Ada yang mau ngirimin hadiah spesial ke kamu! 🎁✨' || E'\n\n' || 'Penasaran siapa dan apa hadiahnya? Jangan sampai terlewat lho, langsung cari tahu partner kamu sekarang juga!',
    'buttonText', 'Cari Hadiahnya 🎁',
    'fileId', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_file_id_mysterious_gift_box'), ''),
    'imageUrl', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_url_mysterious_gift_box'), 'https://images.unsplash.com/photo-1549465220-1a8b9238cd48?w=800')
  ),
  jsonb_build_object(
    'key', 'grumpy_cute_cat',
    'text', 'Kamu darimana aja sih? 😤' || E'\n\n' || 'Kok tega ninggalin aku sendirian di sini... Cepat kembali dan jawab aku sekarang! Aku udah siapin partner yang cocok banget buat kamu.',
    'buttonText', 'Jawab Sekarang 😤',
    'fileId', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_file_id_grumpy_cute_cat'), ''),
    'imageUrl', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_url_grumpy_cute_cat'), 'https://images.unsplash.com/photo-1513360309081-36f5e878fc9e?w=800')
  ),
  jsonb_build_object(
    'key', 'social_match_hearts',
    'text', 'Banyak partner baru yang lagi nungguin kamu nih! ⚡🔥' || E'\n\n' || 'Ada yang cocok banget sama kriteria kamu. Yuk, mulai cari partner baru dan langsung ngobrol seru!',
    'buttonText', 'Mulai Cari Partner ⚡',
    'fileId', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_file_id_social_match_hearts'), ''),
    'imageUrl', COALESCE((SELECT value FROM public.bot_settings WHERE key = 'reengage_url_social_match_hearts'), 'https://images.unsplash.com/photo-1518199266791-5375a83190b7?w=800')
  )
)::text, now()
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.finish_reengagement_batch(p_results jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_sent integer;
  v_blocked integer;
  v_err integer;
  v_warm integer;
  v_cold integer;
  v_date date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  UPDATE telegram_users t SET
    last_reengagement_message_id = CASE WHEN r.status = 'sent' THEN r.message_id ELSE t.last_reengagement_message_id END,
    last_reengagement_sent_at = CASE r.status
      WHEN 'blocked' THEN '2099-12-31T00:00:00+07'::timestamptz
      WHEN 'error' THEN now() - CASE WHEN t.last_active >= now() - interval '21 days' THEN interval '6 days' ELSE interval '13 days' END
      WHEN 'permanent' THEN now() + interval '23 days'
      ELSE t.last_reengagement_sent_at END
  FROM jsonb_to_recordset(p_results) AS r(id bigint, status text, message_id bigint, prev timestamptz, claimed_at timestamptz)
  WHERE t.id = r.id
    AND (r.claimed_at IS NULL OR t.last_reengagement_sent_at = r.claimed_at)
    AND t.last_reengagement_sent_at < '2099-01-01T00:00:00+07'::timestamptz;

  IF COALESCE(jsonb_array_length(p_results), 0) = 0 THEN RETURN; END IF;

  SELECT
    count(*) FILTER (WHERE x->>'status' = 'sent'),
    count(*) FILTER (WHERE x->>'status' = 'blocked'),
    count(*) FILTER (WHERE x->>'status' IN ('error', 'permanent'))
  INTO v_sent, v_blocked, v_err
  FROM jsonb_array_elements(p_results) x;

  SELECT
    count(*) FILTER (WHERE COALESCE(r.last_active, t.last_active) >= now() - interval '21 days'),
    count(*) FILTER (WHERE COALESCE(r.last_active, t.last_active) < now() - interval '21 days')
  INTO v_warm, v_cold
  FROM jsonb_to_recordset(p_results) AS r(id bigint, status text, last_active timestamptz)
  JOIN telegram_users t ON t.id = r.id
  WHERE r.status = 'sent';

  INSERT INTO reengagement_daily_stats(date, sent_count, blocked_count, error_count, sent_7d, sent_30d, updated_at)
  VALUES (v_date, v_sent, v_blocked, v_err, v_warm, v_cold, now())
  ON CONFLICT (date) DO UPDATE SET
    sent_count = reengagement_daily_stats.sent_count + EXCLUDED.sent_count,
    blocked_count = reengagement_daily_stats.blocked_count + EXCLUDED.blocked_count,
    error_count = reengagement_daily_stats.error_count + EXCLUDED.error_count,
    sent_7d = reengagement_daily_stats.sent_7d + EXCLUDED.sent_7d,
    sent_30d = reengagement_daily_stats.sent_30d + EXCLUDED.sent_30d,
    updated_at = now();

  INSERT INTO reengagement_template_daily_stats(date, template_key, sent_count, updated_at)
  SELECT v_date, r.template_key, count(*), now()
  FROM jsonb_to_recordset(p_results) AS r(id bigint, status text, template_key text)
  WHERE r.status = 'sent' AND r.template_key IS NOT NULL AND r.template_key <> ''
  GROUP BY r.template_key
  ON CONFLICT (date, template_key) DO UPDATE SET
    sent_count = reengagement_template_daily_stats.sent_count + EXCLUDED.sent_count,
    updated_at = now();
END $$;
REVOKE ALL ON FUNCTION public.finish_reengagement_batch(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finish_reengagement_batch(jsonb) TO service_role;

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
    IF NOT p_force OR v_existing.status NOT IN ('failed', 'rejected') THEN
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
  IF jsonb_typeof(v_templates) <> 'array' OR jsonb_array_length(v_templates) <> 4 THEN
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

CREATE OR REPLACE FUNCTION public.complete_reengagement_agent_generation(
  p_cycle_id uuid,
  p_lease_token uuid,
  p_champions jsonb,
  p_challengers jsonb
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_cycle public.reengagement_agent_cycles%ROWTYPE;
BEGIN
  IF jsonb_typeof(p_champions) <> 'array' OR jsonb_array_length(p_champions) <> 2
     OR jsonb_typeof(p_challengers) <> 'array' OR jsonb_array_length(p_challengers) <> 2 THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_drafts');
  END IF;
  UPDATE reengagement_agent_cycles SET
    status = 'pending_approval', champions = p_champions, challengers = p_challengers,
    lease_token = NULL, lease_expires_at = NULL, error = NULL
  WHERE id = p_cycle_id AND status = 'generating' AND lease_token = p_lease_token AND lease_expires_at > now()
  RETURNING * INTO v_cycle;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'lease_lost'); END IF;
  RETURN jsonb_build_object('success', true, 'cycle_id', v_cycle.id, 'week_start', v_cycle.week_start, 'analysis_start', v_cycle.analysis_start, 'analysis_end', v_cycle.analysis_end);
END $$;
REVOKE ALL ON FUNCTION public.complete_reengagement_agent_generation(uuid, uuid, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_reengagement_agent_generation(uuid, uuid, jsonb, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.set_reengagement_agent_admin_message(
  p_cycle_id uuid,
  p_message_id bigint,
  p_preview_message_ids jsonb
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_ok boolean;
BEGIN
  UPDATE reengagement_agent_cycles SET admin_message_id = p_message_id, preview_message_ids = COALESCE(p_preview_message_ids, '[]'::jsonb)
  WHERE id = p_cycle_id AND status = 'pending_approval';
  GET DIAGNOSTICS v_ok = ROW_COUNT;
  RETURN v_ok;
END $$;
REVOKE ALL ON FUNCTION public.set_reengagement_agent_admin_message(uuid, bigint, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_reengagement_agent_admin_message(uuid, bigint, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.fail_reengagement_agent_cycle(
  p_cycle_id uuid,
  p_lease_token uuid,
  p_error text,
  p_pause_kind text DEFAULT NULL,
  p_resume_at timestamptz DEFAULT NULL
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE reengagement_agent_cycles SET status = 'failed', error = left(p_error, 1000), lease_token = NULL, lease_expires_at = NULL
  WHERE id = p_cycle_id AND status = 'generating' AND lease_token = p_lease_token;
  IF p_pause_kind IS NOT NULL THEN
    INSERT INTO reengagement_agent_state(job_key, status, pause_reason, resume_at)
    VALUES ('weekly', 'paused', left(p_error, 1000), p_resume_at)
    ON CONFLICT (job_key) DO UPDATE SET status = 'paused', pause_reason = EXCLUDED.pause_reason, resume_at = EXCLUDED.resume_at;
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.fail_reengagement_agent_cycle(uuid, uuid, text, text, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fail_reengagement_agent_cycle(uuid, uuid, text, text, timestamptz) TO service_role;

CREATE OR REPLACE FUNCTION public.resolve_reengagement_agent_cycle(
  p_cycle_id uuid,
  p_admin_id bigint,
  p_action text
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_cycle public.reengagement_agent_cycles%ROWTYPE;
  v_current jsonb;
  v_next jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(726381);
  SELECT * INTO v_cycle FROM reengagement_agent_cycles WHERE id = p_cycle_id FOR UPDATE;
  IF NOT FOUND OR v_cycle.status <> 'pending_approval' THEN
    RETURN jsonb_build_object('success', false, 'error', 'already_resolved');
  END IF;
  IF p_action = 'reject' THEN
    UPDATE reengagement_agent_cycles SET status = 'rejected', resolved_by = p_admin_id, resolved_at = now() WHERE id = p_cycle_id;
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
  END IF;
  IF p_action <> 'approve' THEN RETURN jsonb_build_object('success', false, 'error', 'invalid_action'); END IF;

  SELECT value::jsonb INTO v_current FROM bot_settings WHERE key = 'reengage_active_templates';
  IF v_current IS DISTINCT FROM v_cycle.active_before THEN
    RETURN jsonb_build_object('success', false, 'error', 'active_templates_changed');
  END IF;
  v_next := v_cycle.champions || v_cycle.challengers;
  IF jsonb_array_length(v_next) <> 4 THEN RETURN jsonb_build_object('success', false, 'error', 'invalid_drafts'); END IF;

  UPDATE bot_settings SET value = v_next::text, updated_at = now(), updated_by = p_admin_id WHERE key = 'reengage_active_templates';
  INSERT INTO bot_settings(key, value, updated_at, updated_by)
  SELECT 'reengage_file_id_' || (item->>'key'), item->>'fileId', now(), p_admin_id
  FROM jsonb_array_elements(v_next) item
  WHERE COALESCE(item->>'fileId', '') <> ''
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = p_admin_id;

  UPDATE reengagement_agent_cycles SET status = 'approved', resolved_by = p_admin_id, resolved_at = now() WHERE id = p_cycle_id;
  RETURN jsonb_build_object('success', true, 'status', 'approved', 'templates', v_next);
END $$;
REVOKE ALL ON FUNCTION public.resolve_reengagement_agent_cycle(uuid, bigint, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_reengagement_agent_cycle(uuid, bigint, text) TO service_role;

CREATE OR REPLACE FUNCTION public.resume_reengagement_agent()
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE reengagement_agent_state SET status = 'active', pause_reason = NULL, resume_at = NULL WHERE job_key = 'weekly';
$$;
REVOKE ALL ON FUNCTION public.resume_reengagement_agent() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resume_reengagement_agent() TO service_role;

NOTIFY pgrst, 'reload schema';