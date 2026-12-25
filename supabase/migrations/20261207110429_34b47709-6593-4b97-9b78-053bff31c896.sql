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
  v_target_capacity integer;
  v_lease text;
  v_cursor jsonb;
  v_key text;
  v_warm boolean;
  v_hard_max integer := CASE WHEN v_minutes_wib >= 1140 AND v_minutes_wib < 1320 THEN 20 ELSE 40 END;
  v_daily_capacity constant integer := 11400;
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
    SELECT COALESCE(s.eligible_7d, 0), COALESCE(s.eligible_30d, 0), COALESCE(s.sent_7d, 0), COALESCE(s.sent_30d, 0)
    INTO v_eligible_warm, v_eligible_cold, v_sent_warm, v_sent_cold
    FROM public.reengagement_daily_stats s WHERE s.date = v_today;

    IF COALESCE(v_eligible_warm, 0) + COALESCE(v_eligible_cold, 0) = 0 THEN
      SELECT COALESCE(s.eligible_7d, 0), COALESCE(s.eligible_30d, 0)
      INTO v_eligible_warm, v_eligible_cold
      FROM public.reengagement_daily_stats s
      WHERE s.eligible_count > 0 ORDER BY s.date DESC LIMIT 1;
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
      v_target_capacity := LEAST(v_daily_capacity, COALESCE(v_sent_warm, 0) + COALESCE(v_sent_cold, 0) + v_remaining_slots);

      SELECT value::jsonb INTO v_plan FROM public.bot_settings WHERE key = 'reengage_daily_plan';
      IF v_plan->>'date' IS DISTINCT FROM v_today::text
        OR v_plan->>'cadence' IS DISTINCT FROM '3-5-8'
        OR v_plan->>'pace' IS DISTINCT FROM 'remaining-v1' THEN
        SELECT
          COALESCE(SUM(s.sent_7d) FILTER (WHERE s.date >= v_today - 4), 0),
          COALESCE(SUM(s.sent_30d), 0)
        INTO v_history_warm, v_history_cold
        FROM public.reengagement_daily_stats s
        WHERE s.date BETWEEN v_today - 7 AND v_today - 1;

        v_daily_warm := LEAST(v_eligible_warm, CEIL((v_eligible_warm + v_history_warm) / 5.0)::int);
        v_daily_cold := LEAST(v_eligible_cold, CEIL((v_eligible_cold + v_history_cold) / 8.0)::int);

        -- Skala proporsional ke kapasitas penuh, atau sisa kapasitas saat aturan mulai di tengah hari.
        IF v_daily_warm + v_daily_cold > v_target_capacity THEN
          v_daily_warm := LEAST(v_daily_warm, ROUND(v_target_capacity * v_daily_warm::numeric / (v_daily_warm + v_daily_cold))::int);
          v_daily_cold := LEAST(v_daily_cold, v_target_capacity - v_daily_warm);
          v_daily_warm := LEAST(v_daily_warm, v_target_capacity - v_daily_cold);
        END IF;

        v_plan := jsonb_build_object('date', v_today, 'cadence', '3-5-8', 'pace', 'remaining-v1', 'warm', v_daily_warm, 'cold', v_daily_cold);
        INSERT INTO public.bot_settings(key, value, updated_at)
        VALUES ('reengage_daily_plan', v_plan::text, v_now)
        ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
      END IF;
      v_daily_warm := (v_plan->>'warm')::int;
      v_daily_cold := (v_plan->>'cold')::int;

      v_warm_cap := CEIL(GREATEST(0, v_daily_warm - COALESCE(v_sent_warm, 0)) * v_hard_max / v_remaining_slots::numeric)::int;
      v_cold_cap := CEIL(GREATEST(0, v_daily_cold - COALESCE(v_sent_cold, 0)) * v_hard_max / v_remaining_slots::numeric)::int;
      IF v_warm_cap + v_cold_cap > v_hard_max THEN
        v_warm_cap := LEAST(v_warm_cap, GREATEST(1, ROUND(v_hard_max * v_warm_cap::numeric / NULLIF(v_warm_cap + v_cold_cap, 0))::int));
        v_cold_cap := GREATEST(0, v_hard_max - v_warm_cap);
      END IF;
    END IF;
  END IF;

  FOREACH v_warm IN ARRAY ARRAY[true, false] LOOP
    v_cap := CASE WHEN v_warm THEN v_warm_cap ELSE v_cold_cap END;
    IF v_cap <= 0 THEN CONTINUE; END IF;
    v_count := 0;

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
        UPDATE public.telegram_users t SET last_reengagement_sent_at = v_now
        WHERE t.id = r.id AND t.state = 'idle' AND t.last_active = r.last_active
          AND t.last_reengagement_sent_at IS NOT DISTINCT FROM r.last_reengagement_sent_at
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        RETURNING t.id, t.first_name, t.last_reengagement_message_id, r.last_reengagement_sent_at, v_now, t.last_active, t.last_reengagement_template;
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
        AND (t.last_active, t.id) < (COALESCE((v_cursor->>'at')::timestamptz, 'infinity'::timestamptz), COALESCE((v_cursor->>'id')::bigint, 9223372036854775807))
      ORDER BY t.last_active DESC, t.id DESC
      LIMIT 1000
    LOOP
      v_scanned := v_scanned + 1;
      v_cursor := jsonb_build_object('at', r.last_active, 'id', r.id);
      IF r.last_reengagement_sent_at IS NULL OR r.last_reengagement_sent_at <= v_now - (CASE WHEN v_warm THEN interval '5 days' ELSE interval '8 days' END) THEN
        RETURN QUERY
        UPDATE public.telegram_users t SET last_reengagement_sent_at = v_now
        WHERE t.id = r.id AND t.state = 'idle' AND t.last_active = r.last_active
          AND t.last_reengagement_sent_at IS NOT DISTINCT FROM r.last_reengagement_sent_at
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        RETURNING t.id, t.first_name, t.last_reengagement_message_id, r.last_reengagement_sent_at, v_now, t.last_active, t.last_reengagement_template;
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