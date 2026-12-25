CREATE OR REPLACE FUNCTION public.update_daily_eligible_count()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET statement_timeout TO '15s'
AS $function$
DECLARE
  v_now timestamptz := now();
  v_count_warm integer;
  v_count_cold integer;
  v_today date := (v_now AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  SELECT
    COUNT(*) FILTER (
      WHERE tu.last_active > v_now - interval '16 days'
        AND (tu.last_reengagement_sent_at IS NULL OR tu.last_reengagement_sent_at <= v_now - interval '5 days')
    ),
    COUNT(*) FILTER (
      WHERE tu.last_active <= v_now - interval '16 days'
        AND (tu.last_reengagement_sent_at IS NULL OR tu.last_reengagement_sent_at <= v_now - interval '8 days')
    )
  INTO v_count_warm, v_count_cold
  FROM public.telegram_users tu
  WHERE tu.state = 'idle'
    AND tu.moderation_state = 'normal'
    AND tu.last_active <= v_now - interval '3 days'
    AND (tu.last_reengagement_sent_at IS NULL OR tu.last_reengagement_sent_at < '2099-01-01T00:00:00+07'::timestamptz)
    AND NOT EXISTS (
      SELECT 1 FROM public.blocked_users bu
      WHERE bu.user_id = tu.id AND bu.is_active = true
    );

  INSERT INTO public.reengagement_daily_stats (date, eligible_count, eligible_7d, eligible_30d, updated_at)
  VALUES (v_today, v_count_warm + v_count_cold, v_count_warm, v_count_cold, v_now)
  ON CONFLICT (date)
  DO UPDATE SET
    eligible_count = EXCLUDED.eligible_count,
    eligible_7d = EXCLUDED.eligible_7d,
    eligible_30d = EXCLUDED.eligible_30d,
    updated_at = EXCLUDED.updated_at;
END;
$function$;

CREATE OR REPLACE FUNCTION public.claim_reengagement_candidates(p_limit integer DEFAULT NULL::integer)
RETURNS TABLE(id bigint, first_name text, last_reengagement_message_id bigint, prev_sent_at timestamp with time zone, claimed_at timestamp with time zone, last_active timestamp with time zone, last_reengagement_template text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET statement_timeout TO '5s'
SET lock_timeout TO '500ms'
AS $function$
DECLARE
  v_now timestamptz := now();
  v_wib timestamp := v_now AT TIME ZONE 'Asia/Jakarta';
  v_today date := v_wib::date;
  v_minutes_wib integer := EXTRACT(HOUR FROM v_wib)::int * 60 + EXTRACT(MINUTE FROM v_wib)::int;
  v_remaining_slots integer;
  v_lease text;
  v_cursor jsonb;
  v_key text;
  v_warm boolean;
  v_hard_max integer := CASE WHEN v_minutes_wib >= 1140 AND v_minutes_wib < 1320 THEN 20 ELSE 40 END;
  v_limit integer;
  v_warm_cap integer := 0;
  v_cold_cap integer := 0;
  v_eligible_warm integer := 0;
  v_eligible_cold integer := 0;
  v_sent_warm integer := 0;
  v_sent_cold integer := 0;
  v_history_warm integer := 0;
  v_history_cold integer := 0;
  v_plan jsonb;
  v_daily_warm integer;
  v_daily_cold integer;
  v_cap integer;
  v_count integer;
  v_scanned integer;
  r record;
BEGIN
  IF NOT pg_try_advisory_xact_lock(72811301) THEN RETURN; END IF;
  SELECT value INTO v_lease FROM public.bot_settings WHERE key = 'reengage_drip_lease';
  IF v_lease IS NOT NULL AND v_lease::timestamptz > v_now THEN RETURN; END IF;
  INSERT INTO public.bot_settings(key, value, updated_at)
  VALUES ('reengage_drip_lease', (v_now + interval '100 seconds')::text, v_now)
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;

  IF p_limit IS NOT NULL THEN
    v_limit := LEAST(GREATEST(p_limit, 1), v_hard_max);
    v_warm_cap := CEIL(v_limit * 0.8)::int;
    v_cold_cap := v_limit - v_warm_cap;
  ELSE
    SELECT
      COALESCE(s.eligible_7d, 0),
      COALESCE(s.eligible_30d, 0),
      COALESCE(s.sent_7d, 0),
      COALESCE(s.sent_30d, 0)
    INTO v_eligible_warm, v_eligible_cold, v_sent_warm, v_sent_cold
    FROM public.reengagement_daily_stats s
    WHERE s.date = v_today;

    IF COALESCE(v_eligible_warm, 0) + COALESCE(v_eligible_cold, 0) = 0 THEN
      SELECT COALESCE(s.eligible_7d, 0), COALESCE(s.eligible_30d, 0)
      INTO v_eligible_warm, v_eligible_cold
      FROM public.reengagement_daily_stats s
      WHERE s.eligible_count > 0
      ORDER BY s.date DESC
      LIMIT 1;
    END IF;

    IF COALESCE(v_eligible_warm, 0) + COALESCE(v_eligible_cold, 0) > 0 THEN
      IF v_minutes_wib >= 660 AND v_minutes_wib < 1320 THEN
        v_remaining_slots := GREATEST(1, (
          GREATEST(0, CEIL((1140 - GREATEST(660, v_minutes_wib)) / 2.0)::int) * 40
          + GREATEST(0, CEIL((1320 - GREATEST(1140, v_minutes_wib)) / 2.0)::int) * 20
        ));
      ELSE
        v_remaining_slots := 11400;
      END IF;

      SELECT value::jsonb INTO v_plan FROM public.bot_settings WHERE key = 'reengage_daily_plan';
      IF v_plan->>'date' IS DISTINCT FROM v_today::text OR v_plan->>'cadence' IS DISTINCT FROM '3-5-8' THEN
        SELECT
          COALESCE(SUM(s.sent_7d), 0),
          COALESCE(SUM(s.sent_30d), 0)
        INTO v_history_warm, v_history_cold
        FROM public.reengagement_daily_stats s
        WHERE s.date BETWEEN v_today - 7 AND v_today - 1;

        -- Rata-rata bergerak menyerap gema kirim sebelumnya: hangat /5, lanjutan /8.
        v_plan := jsonb_build_object(
          'date', v_today,
          'cadence', '3-5-8',
          'warm', LEAST(v_eligible_warm, CEIL((v_eligible_warm + v_history_warm) / 5.0)::int),
          'cold', LEAST(v_eligible_cold, CEIL((v_eligible_cold + v_history_cold) / 8.0)::int)
        );
        INSERT INTO public.bot_settings(key, value, updated_at)
        VALUES ('reengage_daily_plan', v_plan::text, v_now)
        ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
      END IF;
      v_daily_warm := (v_plan->>'warm')::int;
      v_daily_cold := (v_plan->>'cold')::int;

      v_warm_cap := CEIL(GREATEST(0, v_daily_warm - COALESCE(v_sent_warm, 0)) * v_hard_max / v_remaining_slots::numeric)::int;
      v_cold_cap := CEIL(GREATEST(0, v_daily_cold - COALESCE(v_sent_cold, 0)) * v_hard_max / v_remaining_slots::numeric)::int;

      IF v_warm_cap + v_cold_cap > v_hard_max THEN
        v_warm_cap := LEAST(
          v_warm_cap,
          GREATEST(1, ROUND(v_hard_max * v_warm_cap::numeric / NULLIF(v_warm_cap + v_cold_cap, 0))::int)
        );
        v_cold_cap := GREATEST(0, v_hard_max - v_warm_cap);
      END IF;
    END IF;
  END IF;

  FOREACH v_warm IN ARRAY ARRAY[true, false] LOOP
    v_cap := CASE WHEN v_warm THEN v_warm_cap ELSE v_cold_cap END;
    IF v_cap <= 0 THEN CONTINUE; END IF;
    v_count := 0;

    -- Pengguna yang baru 3-4 hari pasif tetap didahulukan; pengingat kedua memakai jeda 5 hari.
    IF v_warm THEN
      FOR r IN
        SELECT t.id, t.last_active, t.last_reengagement_sent_at
        FROM public.telegram_users t
        WHERE t.state = 'idle'
          AND (t.last_reengagement_sent_at IS NULL OR t.last_reengagement_sent_at < '2099-01-01T00:00:00+07'::timestamptz)
          AND t.last_active <= v_now - interval '3 days'
          AND t.last_active >= v_now - interval '4 days'
          AND (t.last_reengagement_sent_at IS NULL OR t.last_reengagement_sent_at <= v_now - interval '5 days')
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        ORDER BY t.last_active DESC, t.id DESC
        LIMIT LEAST(v_cap * 4, 200)
      LOOP
        RETURN QUERY
        UPDATE public.telegram_users t
        SET last_reengagement_sent_at = v_now
        WHERE t.id = r.id
          AND t.state = 'idle'
          AND t.last_active = r.last_active
          AND t.last_reengagement_sent_at IS NOT DISTINCT FROM r.last_reengagement_sent_at
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        RETURNING
          t.id, t.first_name, t.last_reengagement_message_id,
          r.last_reengagement_sent_at, v_now, t.last_active, t.last_reengagement_template;
        IF FOUND THEN v_count := v_count + 1; END IF;
        IF v_count >= v_cap THEN EXIT; END IF;
      END LOOP;

      IF v_count >= v_cap THEN CONTINUE; END IF;
    END IF;

    v_key := CASE WHEN v_warm THEN 'reengage_cursor_warm' ELSE 'reengage_cursor_cold' END;
    SELECT NULLIF(value::jsonb, 'null'::jsonb) INTO v_cursor FROM public.bot_settings WHERE key = v_key;
    v_scanned := 0;
    FOR r IN
      SELECT t.id, t.last_active, t.last_reengagement_sent_at
      FROM public.telegram_users t
      WHERE t.state = 'idle'
        AND (t.last_reengagement_sent_at IS NULL OR t.last_reengagement_sent_at < '2099-01-01T00:00:00+07'::timestamptz)
        AND t.last_active <= CASE WHEN v_warm THEN v_now - interval '3 days' ELSE v_now - interval '16 days' END
        AND t.last_active > CASE WHEN v_warm THEN v_now - interval '16 days' ELSE '-infinity'::timestamptz END
        AND (t.last_active, t.id) < (
          COALESCE((v_cursor->>'at')::timestamptz, 'infinity'::timestamptz),
          COALESCE((v_cursor->>'id')::bigint, 9223372036854775807)
        )
      ORDER BY t.last_active DESC, t.id DESC
      LIMIT 1000
    LOOP
      v_scanned := v_scanned + 1;
      v_cursor := jsonb_build_object('at', r.last_active, 'id', r.id);
      IF r.last_reengagement_sent_at IS NULL OR r.last_reengagement_sent_at <= v_now - (CASE WHEN v_warm THEN interval '5 days' ELSE interval '8 days' END) THEN
        RETURN QUERY
        UPDATE public.telegram_users t
        SET last_reengagement_sent_at = v_now
        WHERE t.id = r.id
          AND t.state = 'idle'
          AND t.last_active = r.last_active
          AND t.last_reengagement_sent_at IS NOT DISTINCT FROM r.last_reengagement_sent_at
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        RETURNING
          t.id, t.first_name, t.last_reengagement_message_id,
          r.last_reengagement_sent_at, v_now, t.last_active, t.last_reengagement_template;
        IF FOUND THEN v_count := v_count + 1; END IF;
        IF v_count >= v_cap THEN EXIT; END IF;
      END IF;
    END LOOP;
    IF v_scanned < 1000 AND v_count < v_cap THEN v_cursor := NULL; END IF;
    INSERT INTO public.bot_settings(key, value, updated_at)
    VALUES (v_key, COALESCE(v_cursor::text, 'null'), v_now)
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
  END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.finish_reengagement_batch(p_results jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET statement_timeout TO '5s'
SET lock_timeout TO '500ms'
AS $function$
DECLARE
  v_retry_seconds int := 120;
  v_claims jsonb;
  v_pending jsonb;
  v_valid jsonb;
  v_sent int;
  v_blocked int;
  v_err int;
  v_warm int;
  v_cold int;
  v_date date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  IF jsonb_typeof(p_results) IS DISTINCT FROM 'array' OR jsonb_array_length(p_results) > 40 THEN
    RAISE EXCEPTION 'Expected at most 40 delivery receipts';
  END IF;
  PERFORM pg_advisory_xact_lock(72811301);
  SELECT value::jsonb INTO v_claims FROM public.bot_settings WHERE key = 'reengage_active_claims' FOR UPDATE;
  SELECT COALESCE(jsonb_agg(x), '[]') INTO v_valid
  FROM jsonb_array_elements(p_results) x
  WHERE x->>'status' IN ('sent', 'blocked', 'error', 'permanent', 'unattempted')
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(COALESCE(v_claims, '[]')) c
      WHERE c->>'id' = x->>'id' AND c->>'claimed_at' = x->>'claimed_at'
    );
  IF jsonb_array_length(v_valid) = 0 THEN RETURN; END IF;

  UPDATE public.telegram_users t SET
    last_reengagement_message_id = CASE WHEN r.status = 'sent' THEN r.message_id ELSE t.last_reengagement_message_id END,
    last_reengagement_template = CASE WHEN r.status = 'sent' AND NULLIF(r.template_key, '') IS NOT NULL THEN r.template_key ELSE t.last_reengagement_template END,
    last_reengagement_sent_at = CASE r.status
      WHEN 'blocked' THEN '2099-12-31T00:00:00+07'::timestamptz
      WHEN 'error' THEN r.prev
      WHEN 'unattempted' THEN r.prev
      WHEN 'permanent' THEN now() + interval '23 days'
      ELSE t.last_reengagement_sent_at
    END
  FROM jsonb_to_recordset(v_valid) AS r(id bigint, status text, message_id bigint, prev timestamptz, claimed_at timestamptz, template_key text)
  WHERE t.id = r.id AND t.last_reengagement_sent_at = r.claimed_at;

  SELECT
    count(*) FILTER (WHERE x->>'status' = 'sent'),
    count(*) FILTER (WHERE x->>'status' = 'blocked'),
    count(*) FILTER (WHERE x->>'status' IN ('error', 'permanent')),
    count(*) FILTER (WHERE x->>'status' = 'sent' AND (x->>'last_active')::timestamptz > now() - interval '16 days'),
    count(*) FILTER (WHERE x->>'status' = 'sent' AND (x->>'last_active')::timestamptz <= now() - interval '16 days')
  INTO v_sent, v_blocked, v_err, v_warm, v_cold
  FROM jsonb_array_elements(v_valid) x;

  INSERT INTO public.reengagement_daily_stats(date, sent_count, blocked_count, error_count, sent_7d, sent_30d, updated_at)
  VALUES (v_date, v_sent, v_blocked, v_err, v_warm, v_cold, now())
  ON CONFLICT (date) DO UPDATE SET
    sent_count = reengagement_daily_stats.sent_count + EXCLUDED.sent_count,
    blocked_count = reengagement_daily_stats.blocked_count + EXCLUDED.blocked_count,
    error_count = reengagement_daily_stats.error_count + EXCLUDED.error_count,
    sent_7d = reengagement_daily_stats.sent_7d + EXCLUDED.sent_7d,
    sent_30d = reengagement_daily_stats.sent_30d + EXCLUDED.sent_30d,
    updated_at = now();

  INSERT INTO public.reengagement_template_daily_stats(date, template_key, sent_count, updated_at)
  SELECT v_date, x->>'template_key', count(*), now()
  FROM jsonb_array_elements(v_valid) x
  WHERE x->>'status' = 'sent' AND NULLIF(x->>'template_key', '') IS NOT NULL
  GROUP BY x->>'template_key'
  ON CONFLICT (date, template_key) DO UPDATE SET
    sent_count = reengagement_template_daily_stats.sent_count + EXCLUDED.sent_count,
    updated_at = now();

  SELECT COALESCE(jsonb_agg(c), '[]') INTO v_pending
  FROM jsonb_array_elements(COALESCE(v_claims, '[]')) c
  WHERE NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_valid) x
    WHERE x->>'id' = c->>'id' AND x->>'claimed_at' = c->>'claimed_at'
  );
  UPDATE public.bot_settings SET value = v_pending::text, updated_at = now() WHERE key = 'reengage_active_claims';
  IF jsonb_array_length(v_pending) = 0 THEN
    UPDATE public.bot_settings SET value = now()::text, updated_at = now() WHERE key = 'reengage_drip_lease';
  END IF;
  IF v_err > 0 THEN
    SELECT LEAST(3600, GREATEST(120, COALESCE(max((x->>'retry_after')::int), 120)))
    INTO v_retry_seconds
    FROM jsonb_array_elements(v_valid) x
    WHERE x->>'status' = 'error';
    INSERT INTO public.bot_settings(key, value, updated_at)
    VALUES ('reengage_retry_after', (now() + make_interval(secs => v_retry_seconds))::text, now())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
  END IF;
END;
$function$;