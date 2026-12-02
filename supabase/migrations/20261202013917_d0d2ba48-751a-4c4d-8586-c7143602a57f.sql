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
      WHERE tu.last_active >= v_now - interval '21 days'
        AND (tu.last_reengagement_sent_at IS NULL OR tu.last_reengagement_sent_at <= v_now - interval '7 days')
    ),
    COUNT(*) FILTER (
      WHERE tu.last_active < v_now - interval '21 days'
        AND (tu.last_reengagement_sent_at IS NULL OR tu.last_reengagement_sent_at <= v_now - interval '14 days')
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

CREATE OR REPLACE FUNCTION public.claim_reengagement_drip(p_limit integer DEFAULT NULL)
RETURNS TABLE(
  id bigint,
  first_name text,
  last_reengagement_message_id bigint,
  prev_sent_at timestamp with time zone,
  claimed_at timestamp with time zone,
  last_active timestamp with time zone,
  last_reengagement_template text
)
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
  v_hard_max integer := 80;
  v_limit integer;
  v_warm_cap integer := 40;
  v_cold_cap integer := 10;
  v_eligible_warm integer := 0;
  v_eligible_cold integer := 0;
  v_sent_warm integer := 0;
  v_sent_cold integer := 0;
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
  VALUES ('reengage_drip_lease', (v_now + interval '5 minutes')::text, v_now)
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
        v_remaining_slots := GREATEST(1, CEIL((1320 - v_minutes_wib) / 10.0)::int);
      ELSE
        v_remaining_slots := 66;
      END IF;

      v_daily_warm := CEIL(v_eligible_warm / 7.0)::int;
      v_daily_cold := CEIL(v_eligible_cold / 14.0)::int;

      v_warm_cap := CEIL(GREATEST(0, v_daily_warm - COALESCE(v_sent_warm, 0)) / v_remaining_slots::numeric)::int;
      v_cold_cap := CEIL(GREATEST(0, v_daily_cold - COALESCE(v_sent_cold, 0)) / v_remaining_slots::numeric)::int;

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

    -- Jalur prioritas cepat: pengguna yang baru genap 3-4 hari tidak aktif langsung diproses tanpa menunggu putaran kursor
    IF v_warm THEN
      FOR r IN
        SELECT t.id, t.last_active, t.last_reengagement_sent_at
        FROM public.telegram_users t
        WHERE t.state = 'idle'
          AND (t.last_reengagement_sent_at IS NULL OR t.last_reengagement_sent_at < '2099-01-01T00:00:00+07'::timestamptz)
          AND t.last_active <= v_now - interval '3 days'
          AND t.last_active >= v_now - interval '4 days'
        ORDER BY t.last_active DESC, t.id DESC
        LIMIT LEAST(v_cap * 4, 200)
      LOOP
        IF r.last_reengagement_sent_at IS NULL OR r.last_reengagement_sent_at <= v_now - interval '7 days' THEN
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
            t.id,
            t.first_name,
            t.last_reengagement_message_id,
            r.last_reengagement_sent_at,
            v_now,
            t.last_active,
            t.last_reengagement_template;
          IF FOUND THEN v_count := v_count + 1; END IF;
          IF v_count >= v_cap THEN EXIT; END IF;
        END IF;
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
        AND t.last_active <= CASE WHEN v_warm THEN v_now - interval '3 days' ELSE v_now - interval '21 days' - interval '1 microsecond' END
        AND t.last_active >= CASE WHEN v_warm THEN v_now - interval '21 days' ELSE '-infinity'::timestamptz END
        AND (t.last_active, t.id) < (COALESCE((v_cursor->>'at')::timestamptz, 'infinity'::timestamptz), COALESCE((v_cursor->>'id')::bigint, 9223372036854775807))
      ORDER BY t.last_active DESC, t.id DESC
      LIMIT 1000
    LOOP
      v_scanned := v_scanned + 1;
      v_cursor := jsonb_build_object('at', r.last_active, 'id', r.id);
      IF r.last_reengagement_sent_at IS NULL OR r.last_reengagement_sent_at <= v_now - (CASE WHEN v_warm THEN interval '7 days' ELSE interval '14 days' END) THEN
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
          t.id,
          t.first_name,
          t.last_reengagement_message_id,
          r.last_reengagement_sent_at,
          v_now,
          t.last_active,
          t.last_reengagement_template;
        IF FOUND THEN v_count := v_count + 1; END IF;
        IF v_count >= v_cap THEN EXIT; END IF;
      END IF;
    END LOOP;
    IF v_scanned < 1000 AND v_count < v_cap THEN v_cursor := NULL; END IF;
    INSERT INTO public.bot_settings(key, value, updated_at)
    VALUES (v_key, COALESCE(v_cursor::text, 'null'), v_now)
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
  END LOOP;
END $function$;

REVOKE ALL ON FUNCTION public.claim_reengagement_drip(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_reengagement_drip(integer) TO service_role;
REVOKE ALL ON FUNCTION public.update_daily_eligible_count() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_daily_eligible_count() TO service_role;

SELECT public.update_daily_eligible_count();