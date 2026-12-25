-- Simulated clock and fixtures are entirely rolled back, including function edits.
DO $test$
DECLARE d text; test_now timestamptz; n int; minute int; capacity int; cap int;
  warm_sent int:=0; cold_sent int:=0; warm_cap int; cold_cap int;
BEGIN
  BEGIN
    FOR minute IN SELECT generate_series(660,1318,2) LOOP
      cap:=CASE WHEN minute>=1140 THEN 20 ELSE 40 END;
      capacity:=greatest(0,ceil((1140-greatest(660,minute))/2.0)::int)*40
        + greatest(0,ceil((1320-greatest(1140,minute))/2.0)::int)*20;
      warm_cap:=ceil(greatest(0,1193-warm_sent)*cap/capacity::numeric)::int;
      cold_cap:=ceil(greatest(0,2736-cold_sent)*cap/capacity::numeric)::int;
      IF warm_cap+cold_cap>cap THEN
        warm_cap:=least(warm_cap,greatest(1,round(cap*warm_cap::numeric/nullif(warm_cap+cold_cap,0))::int));
        cold_cap:=greatest(0,cap-warm_cap);
      END IF;
      IF warm_cap+cold_cap>cap THEN RAISE EXCEPTION 'Unsafe slot'; END IF;
      warm_sent:=warm_sent+warm_cap; cold_sent:=cold_sent+cold_cap;
    END LOOP;
    IF warm_sent<>1193 OR cold_sent<>2736 THEN RAISE EXCEPTION 'Daily target incomplete: %/%',warm_sent,cold_sent; END IF;

    test_now:=((now() AT TIME ZONE 'Asia/Jakarta')::date+time '21:58') AT TIME ZONE 'Asia/Jakarta';
    SELECT pg_get_functiondef('public.claim_reengagement_candidates(integer)'::regprocedure) INTO d;
    d:=replace(d,'v_now timestamptz := now();',format('v_now timestamptz := %L::timestamptz;',test_now));
    EXECUTE d;
    INSERT INTO public.telegram_users(id,state,last_active)
    SELECT -906000-g,'idle',test_now-interval '3 days'-g*interval '1 microsecond' FROM generate_series(1,40) g;
    INSERT INTO public.telegram_users(id,state,last_active)
    SELECT -907000-g,'idle',test_now-interval '100 days'-g*interval '1 microsecond' FROM generate_series(1,40) g;
    INSERT INTO public.bot_settings(key,value) VALUES
      ('reengage_drip_lease',(test_now-interval '1 second')::text),
      ('reengage_daily_plan',jsonb_build_object('date',(test_now AT TIME ZONE 'Asia/Jakarta')::date,'cadence','3-5-8','pace','remaining-v1','warm',1000,'cold',1000)::text),
      ('reengage_cursor_cold',jsonb_build_object('at',test_now-interval '100 days'+interval '1 second','id',9223372036854775807)::text)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;
    -- A refresh shrinking the eligible aggregate must not shrink the frozen daily target.
    INSERT INTO public.reengagement_daily_stats(date,eligible_count,eligible_7d,eligible_30d,sent_count,sent_7d,sent_30d)
    VALUES((test_now AT TIME ZONE 'Asia/Jakarta')::date,2,1,1,0,0,0)
    ON CONFLICT(date) DO UPDATE SET eligible_count=2,eligible_7d=1,eligible_30d=1,sent_count=0,sent_7d=0,sent_30d=0;
    SELECT count(*) INTO n FROM public.claim_reengagement_candidates(NULL);
    IF n<>20 THEN RAISE EXCEPTION 'Frozen target/end-of-day cap expected 20 got %',n; END IF;
    UPDATE public.bot_settings SET value=(test_now-interval '1 second')::text WHERE key='reengage_drip_lease';
    UPDATE public.reengagement_daily_stats SET sent_7d=1000,sent_30d=1000,sent_count=2000 WHERE date=(test_now AT TIME ZONE 'Asia/Jakarta')::date;
    SELECT count(*) INTO n FROM public.claim_reengagement_candidates(NULL);
    IF n<>0 THEN RAISE EXCEPTION 'Completed frozen target sent extra'; END IF;
    RAISE EXCEPTION USING ERRCODE='Z0001',MESSAGE='tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN RAISE NOTICE '3929-target capacity, frozen quota and 21:58 cap passed; all writes rolled back'; END;
END $test$;