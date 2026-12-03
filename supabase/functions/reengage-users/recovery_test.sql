-- Run through migration tool. All fixtures and function calls are rolled back.
DO $test$
DECLARE receipts jsonb; receipt jsonb; before_sent integer; n integer;
BEGIN
  BEGIN
    INSERT INTO public.telegram_users(id,first_name,state,last_active)
    VALUES(-905001,'recovery','idle',now()-interval '3 days'),
      (-905002,'retry','idle',now()-interval '3 days'-interval '1 microsecond');
    INSERT INTO public.bot_settings(key,value) VALUES
      ('reengage_drip_lease',(now()-interval '1 second')::text),('reengage_active_claims','[]')
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;
    SELECT jsonb_agg(to_jsonb(d)) INTO receipts FROM public.claim_reengagement_drip(2) d;
    IF jsonb_array_length(receipts)<>2 THEN RAISE EXCEPTION 'Expected two fresh claims'; END IF;
    SELECT x INTO receipt FROM jsonb_array_elements(receipts) x WHERE (x->>'id')::bigint=-905001;
    IF receipt IS NULL THEN RAISE EXCEPTION 'Exactly three-day inactive user not prioritized'; END IF;
    SELECT COALESCE(sent_count,0) INTO before_sent FROM public.reengagement_daily_stats WHERE date=(now() AT TIME ZONE 'Asia/Jakarta')::date;
    receipt:=receipt || jsonb_build_object('status','sent','message_id',9876,'template_key','test_only');
    PERFORM public.finish_reengagement_batch(jsonb_build_array(receipt));
    PERFORM public.finish_reengagement_batch(jsonb_build_array(receipt));
    SELECT sent_count INTO n FROM public.reengagement_daily_stats WHERE date=(now() AT TIME ZONE 'Asia/Jakarta')::date;
    IF n<>COALESCE(before_sent,0)+1 THEN RAISE EXCEPTION 'Repeated checkpoint counted twice'; END IF;
    IF (SELECT jsonb_array_length(value::jsonb) FROM public.bot_settings WHERE key='reengage_active_claims')<>1 THEN RAISE EXCEPTION 'Checkpoint must retain unfinished claim'; END IF;
    UPDATE public.bot_settings SET value=(now()-interval '1 second')::text WHERE key='reengage_drip_lease';
    -- An expired unfinished claim must be immediately selectable again.
    SELECT count(*) INTO n FROM public.claim_reengagement_drip(1);
    IF (SELECT last_reengagement_message_id FROM public.telegram_users WHERE id=-905001)<>9876 THEN RAISE EXCEPTION 'Confirmed delivery lost during recovery'; END IF;
    IF n<>1 THEN RAISE EXCEPTION 'Expired claim not selectable again'; END IF;
    IF NOT EXISTS(SELECT 1 FROM public.bot_settings,jsonb_array_elements(value::jsonb) x WHERE key='reengage_active_claims' AND (x->>'id')::bigint=-905002) THEN RAISE EXCEPTION 'Wrong claim recovered'; END IF;
    -- Release the latest claim as a transient failure; eligible again, not delayed one day.
    SELECT value::jsonb INTO receipts FROM public.bot_settings WHERE key='reengage_active_claims';
    PERFORM public.finish_reengagement_batch((SELECT jsonb_agg(x || jsonb_build_object('status','error','retry_after',600)) FROM jsonb_array_elements(receipts) x));
    IF (SELECT last_reengagement_sent_at FROM public.telegram_users WHERE id=-905002) IS NOT NULL THEN RAISE EXCEPTION 'Transient failure delayed eligible user'; END IF;
    IF (SELECT value::timestamptz FROM public.bot_settings WHERE key='reengage_retry_after') IS DISTINCT FROM now()+interval '10 minutes' THEN RAISE EXCEPTION 'Telegram retry_after not respected'; END IF;
    RAISE EXCEPTION USING ERRCODE='Z0001',MESSAGE='tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN RAISE NOTICE 'Recovery, checkpoint idempotence and same-day retry passed; all writes rolled back'; END;
END $test$;