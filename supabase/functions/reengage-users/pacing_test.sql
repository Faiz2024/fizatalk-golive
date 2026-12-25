-- Execute through the migration tool; all fixtures and claims roll back.
DO $test$
DECLARE
  receipts jsonb;
  n integer;
  v_minutes integer;
  v_slots integer;
  v_cap integer;
BEGIN
  BEGIN
    INSERT INTO public.telegram_users(id, first_name, state, last_active, last_reengagement_sent_at)
    VALUES
      (-903001, 'fresh-boundary', 'idle', now() - interval '3 days', NULL),
      (-903002, 'fresh-returning', 'idle', now() - interval '3 days' - interval '1 microsecond', now() - interval '8 days'),
      (-903003, 'too-recent', 'idle', now() - interval '3 days' + interval '1 second', NULL),
      (-903004, 'cooldown', 'idle', now() - interval '3 days' - interval '2 microseconds', now() - interval '4 days');
    INSERT INTO public.telegram_users(id, first_name, state, last_active)
    SELECT -904000-g, 'fresh-fixture', 'idle', now()-interval '3 days'-g*interval '1 millisecond'
    FROM generate_series(1,80) g;

    INSERT INTO public.bot_settings(key, value) VALUES
      ('reengage_daily_plan',jsonb_build_object('date',(now() AT TIME ZONE 'Asia/Jakarta')::date,'cadence','3-5-8','pace','remaining-v1','warm',1000,'cold',1000)::text),
      ('reengage_drip_lease', (now()-interval '1 second')::text),
      ('reengage_cursor_warm', jsonb_build_object('at', now()-interval '14 days','id',9223372036854775807)::text),
      ('reengage_cursor_cold', 'null')
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;

    INSERT INTO public.reengagement_daily_stats(date, eligible_count, eligible_7d, eligible_30d, sent_count, sent_7d, sent_30d)
    VALUES ((now() AT TIME ZONE 'Asia/Jakarta')::date, 21000, 7000, 14000, 0, 0, 0)
    ON CONFLICT(date) DO UPDATE SET eligible_count=21000, eligible_7d=7000, eligible_30d=14000,
      sent_count=0, sent_7d=0, sent_30d=0;

    SELECT COALESCE(jsonb_agg(to_jsonb(d)), '[]'::jsonb) INTO receipts
    FROM public.claim_reengagement_candidates(NULL) d;
    v_minutes := extract(hour FROM now() AT TIME ZONE 'Asia/Jakarta')::int*60
      + extract(minute FROM now() AT TIME ZONE 'Asia/Jakarta')::int;
    v_slots := CASE WHEN v_minutes >= 660 AND v_minutes < 1320
      THEN greatest(1,greatest(0,ceil((1140-greatest(660,v_minutes))/2.0)::int)*40
        + greatest(0,ceil((1320-greatest(1140,v_minutes))/2.0)::int)*20) ELSE 11400 END;
    v_cap := least(40,ceil(1000.0*(CASE WHEN v_minutes>=1140 AND v_minutes<1320 THEN 20 ELSE 40 END)/v_slots)::int);
    SELECT count(*) INTO n FROM jsonb_array_elements(receipts) r
    WHERE (r->>'last_active')::timestamptz > now()-interval '16 days';
    IF n <> v_cap THEN RAISE EXCEPTION 'Dynamic warm quota expected %, got %', v_cap,n; END IF;
    IF jsonb_array_length(receipts) > 40 THEN RAISE EXCEPTION 'Batch exceeds 40'; END IF;
    SELECT count(*) INTO n FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint IN (-903001,-903002);
    IF n <> 2 THEN RAISE EXCEPTION 'Exactly 3-day inactive and returning users must bypass 14-day cursor'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint IN (-903003,-903004)) THEN
      RAISE EXCEPTION 'Recent or cooldown user selected';
    END IF;
    SELECT count(*) INTO n FROM public.claim_reengagement_candidates(NULL);
    IF n <> 0 THEN RAISE EXCEPTION 'Lease must prevent overlapping claims'; END IF;

    UPDATE public.bot_settings SET value=(now()-interval '1 second')::text WHERE key='reengage_drip_lease';
    UPDATE public.reengagement_daily_stats SET sent_7d=1000,sent_30d=1000,sent_count=2000
    WHERE date=(now() AT TIME ZONE 'Asia/Jakarta')::date;
    SELECT count(*) INTO n FROM public.claim_reengagement_candidates(NULL);
    IF n <> 0 THEN RAISE EXCEPTION 'Fulfilled daily quotas must not send more'; END IF;

    RAISE EXCEPTION USING ERRCODE='Z0001', MESSAGE='tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN
    RAISE NOTICE 'Dynamic pacing, 3-day priority, cooldown and lease tests passed; all writes rolled back';
  END;
END $test$;