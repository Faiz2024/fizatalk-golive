DO $migration$
DECLARE d text;
BEGIN
  SELECT pg_get_functiondef('public.claim_reengagement_drip(integer)'::regprocedure) INTO d;
  IF position('v_hard_max integer := 80;' in d)=0 OR position('/ v_remaining_slots::numeric' in d)=0 THEN RAISE EXCEPTION 'Unexpected existing claim definition'; END IF;
  d := replace(d, 'FUNCTION public.claim_reengagement_drip(', 'FUNCTION public.claim_reengagement_candidates(');
  d := replace(d, 'v_hard_max integer := 80;', 'v_hard_max integer := CASE WHEN v_minutes_wib >= 1140 AND v_minutes_wib < 1320 THEN 20 ELSE 40 END;');
  d := replace(d, 'v_warm_cap integer := 40;', 'v_warm_cap integer := 32;');
  d := replace(d, 'v_cold_cap integer := 10;', 'v_cold_cap integer := 8;');
  d := replace(d, $old$interval '5 minutes'$old$, $new$interval '100 seconds'$new$);
  d := replace(d, 'CEIL((1320 - v_minutes_wib) / 10.0)::int', '(GREATEST(0, CEIL((1140 - GREATEST(660, v_minutes_wib)) / 2.0)::int) * 40 + GREATEST(0, CEIL((1320 - GREATEST(1140, v_minutes_wib)) / 2.0)::int) * 20)');
  d := replace(d, 'v_remaining_slots := 66;', 'v_remaining_slots := 11400;');
  d := replace(d, '/ v_remaining_slots::numeric', '* v_hard_max / v_remaining_slots::numeric');
  EXECUTE d;
END $migration$;
REVOKE ALL ON FUNCTION public.claim_reengagement_candidates(integer) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.claim_reengagement_drip(p_limit integer DEFAULT NULL)
RETURNS TABLE(id bigint, first_name text, last_reengagement_message_id bigint, prev_sent_at timestamptz, claimed_at timestamptz, last_active timestamptz, last_reengagement_template text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public SET statement_timeout = '5s' SET lock_timeout = '500ms'
AS $fn$
DECLARE v_now timestamptz := now(); v_lease timestamptz; v_retry timestamptz; v_claims jsonb; v_new jsonb := '[]'; r record;
BEGIN
  IF NOT pg_try_advisory_xact_lock(72811301) THEN RETURN; END IF;
  IF p_limit IS NULL AND (extract(hour from v_now AT TIME ZONE 'Asia/Jakarta') < 11 OR extract(hour from v_now AT TIME ZONE 'Asia/Jakarta') >= 22) THEN RETURN; END IF;
  SELECT value::timestamptz INTO v_lease FROM public.bot_settings WHERE key='reengage_drip_lease';
  IF v_lease > v_now THEN RETURN; END IF;
  SELECT value::jsonb INTO v_claims FROM public.bot_settings WHERE key='reengage_active_claims';
  IF jsonb_array_length(COALESCE(v_claims,'[]')) > 0 THEN
    UPDATE public.telegram_users t SET last_reengagement_sent_at=r.prev
    FROM jsonb_to_recordset(v_claims) AS r(id bigint, prev timestamptz, claimed_at timestamptz)
    WHERE t.id=r.id AND t.last_reengagement_sent_at=r.claimed_at;
    UPDATE public.bot_settings SET value='[]',updated_at=v_now WHERE key='reengage_active_claims';
  END IF;
  SELECT value::timestamptz INTO v_retry FROM public.bot_settings WHERE key='reengage_retry_after';
  IF p_limit IS NULL AND v_retry > v_now THEN RETURN; END IF;
  FOR r IN SELECT * FROM public.claim_reengagement_candidates(p_limit) LOOP
    v_new := v_new || jsonb_build_array(jsonb_build_object('id',r.id,'prev',r.prev_sent_at,'claimed_at',r.claimed_at));
    id:=r.id; first_name:=r.first_name; last_reengagement_message_id:=r.last_reengagement_message_id;
    prev_sent_at:=r.prev_sent_at; claimed_at:=r.claimed_at; last_active:=r.last_active; last_reengagement_template:=r.last_reengagement_template;
    RETURN NEXT;
  END LOOP;
  IF jsonb_array_length(v_new)>0 THEN
    INSERT INTO public.bot_settings(key,value,updated_at) VALUES ('reengage_active_claims',v_new::text,v_now)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value,updated_at=EXCLUDED.updated_at;
  ELSE
    UPDATE public.bot_settings SET value=v_now::text,updated_at=v_now WHERE key='reengage_drip_lease';
  END IF;
END $fn$;
REVOKE ALL ON FUNCTION public.claim_reengagement_drip(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.claim_reengagement_drip(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.finish_reengagement_batch(p_results jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public SET statement_timeout='5s' SET lock_timeout='500ms'
AS $fn$
DECLARE v_claims jsonb; v_pending jsonb; v_valid jsonb; v_sent int; v_blocked int; v_err int; v_warm int; v_cold int; v_date date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  IF jsonb_typeof(p_results) IS DISTINCT FROM 'array' OR jsonb_array_length(p_results)>40 THEN RAISE EXCEPTION 'Expected at most 40 delivery receipts'; END IF;
  PERFORM pg_advisory_xact_lock(72811301);
  SELECT value::jsonb INTO v_claims FROM public.bot_settings WHERE key='reengage_active_claims' FOR UPDATE;
  SELECT COALESCE(jsonb_agg(x), '[]') INTO v_valid FROM jsonb_array_elements(p_results) x
  WHERE x->>'status' IN ('sent','blocked','error','permanent','unattempted')
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(v_claims,'[]')) c WHERE c->>'id'=x->>'id' AND c->>'claimed_at'=x->>'claimed_at');
  IF jsonb_array_length(v_valid)=0 THEN RETURN; END IF;
  UPDATE public.telegram_users t SET
    last_reengagement_message_id=CASE WHEN r.status='sent' THEN r.message_id ELSE t.last_reengagement_message_id END,
    last_reengagement_template=CASE WHEN r.status='sent' AND NULLIF(r.template_key,'') IS NOT NULL THEN r.template_key ELSE t.last_reengagement_template END,
    last_reengagement_sent_at=CASE r.status WHEN 'blocked' THEN '2099-12-31T00:00:00+07'::timestamptz WHEN 'error' THEN r.prev WHEN 'unattempted' THEN r.prev WHEN 'permanent' THEN now()+interval '23 days' ELSE t.last_reengagement_sent_at END
  FROM jsonb_to_recordset(v_valid) AS r(id bigint,status text,message_id bigint,prev timestamptz,claimed_at timestamptz,template_key text)
  WHERE t.id=r.id AND t.last_reengagement_sent_at=r.claimed_at;
  SELECT count(*) FILTER(WHERE x->>'status'='sent'),count(*) FILTER(WHERE x->>'status'='blocked'),count(*) FILTER(WHERE x->>'status' IN ('error','permanent')),
    count(*) FILTER(WHERE x->>'status'='sent' AND (x->>'last_active')::timestamptz >= now()-interval '21 days'),
    count(*) FILTER(WHERE x->>'status'='sent' AND (x->>'last_active')::timestamptz < now()-interval '21 days')
  INTO v_sent,v_blocked,v_err,v_warm,v_cold FROM jsonb_array_elements(v_valid) x;
  INSERT INTO public.reengagement_daily_stats(date,sent_count,blocked_count,error_count,sent_7d,sent_30d,updated_at)
  VALUES(v_date,v_sent,v_blocked,v_err,v_warm,v_cold,now()) ON CONFLICT(date) DO UPDATE SET
    sent_count=reengagement_daily_stats.sent_count+EXCLUDED.sent_count,blocked_count=reengagement_daily_stats.blocked_count+EXCLUDED.blocked_count,
    error_count=reengagement_daily_stats.error_count+EXCLUDED.error_count,sent_7d=reengagement_daily_stats.sent_7d+EXCLUDED.sent_7d,sent_30d=reengagement_daily_stats.sent_30d+EXCLUDED.sent_30d,updated_at=now();
  INSERT INTO public.reengagement_template_daily_stats(date,template_key,sent_count,updated_at)
  SELECT v_date,x->>'template_key',count(*),now() FROM jsonb_array_elements(v_valid) x WHERE x->>'status'='sent' AND NULLIF(x->>'template_key','') IS NOT NULL GROUP BY x->>'template_key'
  ON CONFLICT(date,template_key) DO UPDATE SET sent_count=reengagement_template_daily_stats.sent_count+EXCLUDED.sent_count,updated_at=now();
  SELECT COALESCE(jsonb_agg(c),'[]') INTO v_pending FROM jsonb_array_elements(COALESCE(v_claims,'[]')) c
  WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_valid) x WHERE x->>'id'=c->>'id' AND x->>'claimed_at'=c->>'claimed_at');
  UPDATE public.bot_settings SET value=v_pending::text,updated_at=now() WHERE key='reengage_active_claims';
  IF jsonb_array_length(v_pending)=0 THEN UPDATE public.bot_settings SET value=now()::text,updated_at=now() WHERE key='reengage_drip_lease'; END IF;
  IF v_err>0 THEN
    INSERT INTO public.bot_settings(key,value,updated_at) VALUES('reengage_retry_after',(now()+interval '2 minutes')::text,now()) ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value,updated_at=EXCLUDED.updated_at;
  END IF;
END $fn$;
REVOKE ALL ON FUNCTION public.finish_reengagement_batch(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.finish_reengagement_batch(jsonb) TO service_role;