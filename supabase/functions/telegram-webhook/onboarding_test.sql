-- Run through the migration tool. All synthetic users and pairing changes roll back.
DO $test$
DECLARE r jsonb;
BEGIN
  BEGIN
    IF public.can_choose_onboarding_profile(now()-interval '24 hours'+interval '1 microsecond') THEN
      RAISE EXCEPTION 'Profile must remain deferred before 24 hours';
    END IF;
    IF NOT public.can_choose_onboarding_profile(now()-interval '24 hours') THEN
      RAISE EXCEPTION 'Profile must be available at exactly 24 hours';
    END IF;
    INSERT INTO public.telegram_users(id,first_name,created_at,gender,location,tos_version_seen)
    VALUES (-905501,'onboarding-test',now()-interval '23 hours',NULL,NULL,1),
      (-905502,'onboarding-24h',now()-interval '24 hours',NULL,NULL,1),
      (-905503,'onboarding-location',now()-interval '24 hours','cewek',NULL,1),
      (-905504,'onboarding-moderation',now()-interval '1 hour',NULL,NULL,1);
    r := public.update_user_gender(-905501,'cowok')::jsonb;
    IF r->>'error' IS DISTINCT FROM 'profile_deferred' THEN RAISE EXCEPTION 'Old gender button bypassed age gate'; END IF;
    r := public.update_user_location(-905501,'Jawa Barat')::jsonb;
    IF r->>'error' IS DISTINCT FROM 'profile_deferred' THEN RAISE EXCEPTION 'Old location button bypassed age gate'; END IF;
    r := public.comprehensive_search_action(-905501)::jsonb;
    IF r->>'action' IN ('needs_gender','needs_location') OR NOT (r->>'success')::boolean THEN
      RAISE EXCEPTION 'New user cannot search without profile: %',r;
    END IF;
    IF NOT EXISTS(SELECT 1 FROM public.telegram_users WHERE id=-905501 AND state IN ('waiting','chatting') AND gender IS NULL AND location IS NULL) THEN
      RAISE EXCEPTION 'First-day user not matched/queued or attributes fabricated';
    END IF;
    r := public.comprehensive_search_action(-905502)::jsonb;
    IF r->>'action' IS DISTINCT FROM 'needs_gender' THEN RAISE EXCEPTION 'Exactly 24h must request gender: %',r; END IF;
    r := public.comprehensive_search_action(-905503)::jsonb;
    IF r->>'action' IS DISTINCT FROM 'needs_location' THEN RAISE EXCEPTION 'Missing location must be requested: %',r; END IF;
    r := public.update_user_gender(-905502,'cowok')::jsonb;
    IF NOT (r->>'success')::boolean OR NOT (r->>'needs_location')::boolean THEN RAISE EXCEPTION '24h gender update failed'; END IF;
    r := public.update_user_location(-905502,'Jawa Barat')::jsonb;
    IF NOT (r->>'success')::boolean THEN RAISE EXCEPTION '24h location update failed'; END IF;
    UPDATE public.telegram_users SET moderation_state='pending_review' WHERE id=-905504;
    r := public.comprehensive_search_action(-905504)::jsonb;
    IF r->>'error' IS DISTINCT FROM 'moderation_hold' THEN RAISE EXCEPTION 'Onboarding bypassed moderation'; END IF;
    RAISE EXCEPTION USING ERRCODE='Z0001',MESSAGE='onboarding_tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN
    RAISE NOTICE '24h, profile gates, real search RPC and moderation passed; all fixtures rolled back';
  END;
END $test$;