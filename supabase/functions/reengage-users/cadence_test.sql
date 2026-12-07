-- Execute through the migration tool; every fixture, claim and statistic change rolls back.
DO $test$
DECLARE
  receipts jsonb;
  plan jsonb;
  v_today date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  BEGIN
    INSERT INTO public.telegram_users(id, first_name, state, last_active, last_reengagement_sent_at, moderation_state)
    VALUES
      (-910001, 'first-plus-3', 'idle', now() - interval '3 days', NULL, 'normal'),
      (-910002, 'second-plus-5', 'idle', now() - interval '3 days' - interval '1 microsecond', now() - interval '5 days', 'normal'),
      (-910003, 'second-too-soon', 'idle', now() - interval '3 days' - interval '2 microseconds', now() - interval '5 days' + interval '1 second', 'normal'),
      (-910004, 'next-plus-8', 'idle', now() - interval '100 days', now() - interval '8 days', 'normal'),
      (-910005, 'next-too-soon', 'idle', now() - interval '100 days' - interval '1 microsecond', now() - interval '8 days' + interval '1 second', 'normal'),
      (-910006, 'first-too-soon', 'idle', now() - interval '3 days' + interval '1 second', NULL, 'normal'),
      (-910007, 'blocked-bot', 'idle', now() - interval '100 days' - interval '2 microseconds', NULL, 'normal'),
      (-910008, 'moderation', 'idle', now() - interval '100 days' - interval '3 microseconds', NULL, 'pending_review'),
      (-910009, 'blocked-admin', 'idle', now() - interval '100 days' - interval '4 microseconds', NULL, 'normal');
    UPDATE public.telegram_users SET last_reengagement_sent_at='2099-12-31T00:00:00+07' WHERE id=-910007;
    INSERT INTO public.blocked_users(user_id, reason, is_active)
    VALUES (-910009, 'cadence-test', true);

    INSERT INTO public.bot_settings(key, value) VALUES
      ('reengage_active_claims', '[]'),
      ('reengage_drip_lease', (now() - interval '1 second')::text),
      ('reengage_cursor_warm', jsonb_build_object('at', now() - interval '3 days' + interval '1 second', 'id', 9223372036854775807)::text),
      ('reengage_cursor_cold', jsonb_build_object('at', now() - interval '100 days' + interval '1 second', 'id', 9223372036854775807)::text)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;

    SELECT COALESCE(jsonb_agg(to_jsonb(d)), '[]'::jsonb) INTO receipts
    FROM public.claim_reengagement_candidates(10) d;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint=-910001) THEN
      RAISE EXCEPTION 'First reminder was not eligible at exactly +3 days';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint=-910002) THEN
      RAISE EXCEPTION 'Second reminder was not eligible at exactly +5 days';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint=-910004) THEN
      RAISE EXCEPTION 'Following reminder was not eligible at exactly +8 days';
    END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint IN (-910003,-910005,-910006,-910007,-910008,-910009)) THEN
      RAISE EXCEPTION 'Too-recent, blocked or moderated user was selected';
    END IF;

    -- Controlled rolling histories: warm uses the previous 4 days; cold uses the previous 7.
    INSERT INTO public.reengagement_daily_stats(date)
    SELECT v_today-g FROM generate_series(0,8) g
    ON CONFLICT(date) DO NOTHING;
    UPDATE public.reengagement_daily_stats SET sent_7d=0, sent_30d=0
    WHERE date BETWEEN v_today-8 AND v_today;
    UPDATE public.reengagement_daily_stats SET sent_7d=100 WHERE date BETWEEN v_today-4 AND v_today-1;
    UPDATE public.reengagement_daily_stats SET sent_7d=10000 WHERE date=v_today-5;
    UPDATE public.reengagement_daily_stats SET sent_30d=200 WHERE date=v_today-7;
    UPDATE public.reengagement_daily_stats SET sent_30d=200 WHERE date=v_today-1;
    UPDATE public.reengagement_daily_stats SET sent_30d=1200 WHERE date=v_today-4;
    UPDATE public.reengagement_daily_stats SET
      eligible_count=2600, eligible_7d=1000, eligible_30d=1600,
      sent_count=0, sent_7d=0, sent_30d=0
    WHERE date=v_today;
    INSERT INTO public.bot_settings(key,value) VALUES
      ('reengage_daily_plan','{}'),
      ('reengage_drip_lease',(now()-interval '1 second')::text)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;

    PERFORM public.claim_reengagement_candidates(NULL);
    SELECT value::jsonb INTO plan FROM public.bot_settings WHERE key='reengage_daily_plan';
    IF plan->>'cadence' IS DISTINCT FROM '3-5-8' THEN RAISE EXCEPTION 'Cadence version missing'; END IF;
    IF (plan->>'warm')::int<>280 THEN RAISE EXCEPTION 'Rolling 5-day target expected 280, got %',plan->>'warm'; END IF;
    IF (plan->>'cold')::int<>400 THEN RAISE EXCEPTION 'Rolling 8-day target expected 400, got %',plan->>'cold'; END IF;

    -- Raw targets 4.080 + 10.200 must be scaled to the safe 11.400 daily capacity.
    UPDATE public.reengagement_daily_stats SET eligible_count=100000, eligible_7d=20000, eligible_30d=80000 WHERE date=v_today;
    INSERT INTO public.bot_settings(key,value) VALUES
      ('reengage_daily_plan','{}'),
      ('reengage_drip_lease',(now()-interval '1 second')::text)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;
    PERFORM public.claim_reengagement_candidates(NULL);
    SELECT value::jsonb INTO plan FROM public.bot_settings WHERE key='reengage_daily_plan';
    IF (plan->>'warm')::int<>3257 OR (plan->>'cold')::int<>8143 THEN
      RAISE EXCEPTION 'Capacity-scaled targets expected 3257/8143, got %/%',plan->>'warm',plan->>'cold';
    END IF;
    IF (plan->>'warm')::int+(plan->>'cold')::int<>11400 THEN RAISE EXCEPTION 'Safe daily capacity exceeded'; END IF;

    RAISE EXCEPTION USING ERRCODE='Z0001', MESSAGE='tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN
    RAISE NOTICE '+3/+5/+8 boundaries, exclusions and rolling quotas passed; all writes rolled back';
  END;
END $test$;
