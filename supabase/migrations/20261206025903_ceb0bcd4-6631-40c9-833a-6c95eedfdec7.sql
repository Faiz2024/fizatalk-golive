-- All fixtures roll back; run the complete file through the migration tool.
DO $test$
DECLARE r jsonb; v_source text; n bigint;
BEGIN
  BEGIN
    IF EXISTS (SELECT 1 FROM public.telegram_users WHERE id BETWEEN 900006120001 AND 900006120008) THEN
      RAISE EXCEPTION 'Fixture IDs already exist';
    END IF;
    INSERT INTO public.telegram_users(id,first_name) VALUES (900006120001,'existing'),(900006120002,'referrer');
    r := public.register_onboarding_start(900006120001,'existing',NULL,900006120002);
    IF (r->>'is_new')::boolean OR (r->'user'->>'acquisition_pending')::boolean THEN RAISE EXCEPTION 'Existing user surveyed'; END IF;
    r := public.set_acquisition_source(900006120001,'tiktok');
    IF (r->>'success')::boolean THEN RAISE EXCEPTION 'Existing user attribution changed'; END IF;
    r := public.register_onboarding_start(900006120003,'new',NULL,900006120002);
    IF NOT (r->>'is_new')::boolean OR NOT (r->'user'->>'acquisition_pending')::boolean THEN RAISE EXCEPTION 'New user missing survey'; END IF;
    IF NOT EXISTS(SELECT 1 FROM public.referrals WHERE referred_id=900006120003 AND referrer_id=900006120002) THEN RAISE EXCEPTION 'Referral lost'; END IF;
    r := public.register_onboarding_start(900006120003,'retry',NULL,900006120001);
    IF (r->>'is_new')::boolean OR NOT (r->'user'->>'acquisition_pending')::boolean THEN RAISE EXCEPTION 'Repeated start skipped unanswered survey'; END IF;
    r := public.set_acquisition_source(900006120003,'invalid');
    IF (r->>'success')::boolean THEN RAISE EXCEPTION 'Invalid source accepted'; END IF;
    r := public.set_acquisition_source(900006120003,'tiktok');
    IF NOT (r->>'changed')::boolean THEN RAISE EXCEPTION 'First source not saved'; END IF;
    r := public.set_acquisition_source(900006120003,'telegram');
    IF (r->>'changed')::boolean OR r->>'source' IS DISTINCT FROM 'tiktok' THEN RAISE EXCEPTION 'Repeat overwrote source'; END IF;
    IF EXISTS(SELECT 1 FROM public.telegram_users WHERE id=900006120003 AND (acquisition_pending OR tos_version_seen<1 OR gender IS NOT NULL OR location IS NOT NULL)) THEN RAISE EXCEPTION 'Completion changed profile or pending flag'; END IF;
    IF NOT EXISTS(SELECT 1 FROM public.telegram_users WHERE id=900006120003 AND referred_by=900006120002) THEN RAISE EXCEPTION 'Referral overwritten'; END IF;
    r := public.register_onboarding_start(900006120003,'again');
    IF (r->'user'->>'acquisition_pending')::boolean THEN RAISE EXCEPTION 'Completed survey repeated'; END IF;
    FOREACH v_source IN ARRAY ARRAY['telegram','friend','instagram_x','other'] LOOP
      -- Use a unique fixture for each allowed source.
      n := 900006120004 + array_position(ARRAY['telegram','friend','instagram_x','other'],v_source);
      PERFORM public.register_onboarding_start(n,'source-test');
      r := public.set_acquisition_source(n,v_source);
      IF NOT (r->>'success')::boolean OR r->>'source' IS DISTINCT FROM v_source THEN RAISE EXCEPTION 'Allowed source rejected'; END IF;
    END LOOP;
    IF has_function_privilege('anon','public.set_acquisition_source(bigint,text)','EXECUTE') OR has_function_privilege('authenticated','public.register_onboarding_start(bigint,text,text,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Public RPC access'; END IF;
    RAISE EXCEPTION USING ERRCODE='Z0001', MESSAGE='acquisition_tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN
    RAISE NOTICE 'New/existing users, first source, validation, referrals and private RPCs passed; fixtures rolled back';
  END;
END $test$;