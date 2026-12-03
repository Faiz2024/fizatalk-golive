DO $migration$ DECLARE d text; BEGIN
 SELECT pg_get_functiondef('public.finish_reengagement_batch(jsonb)'::regprocedure) INTO d;
 d:=replace(d,'DECLARE v_claims jsonb;', 'DECLARE v_retry_seconds int := 120; v_claims jsonb;');
 d:=replace(d,'IF v_err>0 THEN', $new$IF v_err>0 THEN
    SELECT LEAST(3600,GREATEST(120,COALESCE(max((x->>'retry_after')::int),120))) INTO v_retry_seconds FROM jsonb_array_elements(v_valid) x WHERE x->>'status'='error';$new$);
 d:=replace(d,$old$(now()+interval '2 minutes')$old$, $new$(now()+make_interval(secs=>v_retry_seconds))$new$);
 EXECUTE d;
 SELECT pg_get_functiondef('public.claim_reengagement_candidates(integer)'::regprocedure) INTO d;
 d:=replace(d,'v_warm_cap integer := 32;', 'v_warm_cap integer := 0;');
 d:=replace(d,'v_cold_cap integer := 8;', 'v_cold_cap integer := 0;');
 EXECUTE d;
END $migration$;