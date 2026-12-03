DO $migration$
DECLARE d text;
BEGIN
  SELECT pg_get_functiondef('public.claim_reengagement_candidates(integer)'::regprocedure) INTO d;
  IF position('v_daily_warm := CEIL(v_eligible_warm / 7.0)::int;' in d)=0 THEN RAISE EXCEPTION 'Unexpected quota definition'; END IF;
  d:=replace(d,'v_daily_warm integer;','v_plan jsonb; v_daily_warm integer;');
  d:=replace(d,'v_daily_warm := CEIL(v_eligible_warm / 7.0)::int;', $new$
      SELECT value::jsonb INTO v_plan FROM public.bot_settings WHERE key='reengage_daily_plan';
      IF v_plan->>'date' IS DISTINCT FROM v_today::text THEN
        v_plan:=jsonb_build_object('date',v_today,'warm',CEIL(v_eligible_warm/7.0)::int,'cold',CEIL(v_eligible_cold/14.0)::int);
        INSERT INTO public.bot_settings(key,value,updated_at) VALUES('reengage_daily_plan',v_plan::text,v_now)
        ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value,updated_at=EXCLUDED.updated_at;
      END IF;
      v_daily_warm := (v_plan->>'warm')::int;
$new$);
  d:=replace(d,'v_daily_cold := CEIL(v_eligible_cold / 14.0)::int;', $new$v_daily_cold := (v_plan->>'cold')::int;$new$);
  EXECUTE d;
END $migration$;