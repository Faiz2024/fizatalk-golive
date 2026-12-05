CREATE OR REPLACE FUNCTION public.can_choose_onboarding_profile(p_created_at timestamptz, p_now timestamptz DEFAULT now()) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = public AS $$ SELECT COALESCE(p_created_at <= p_now - interval '24 hours', false) $$;
REVOKE ALL ON FUNCTION public.can_choose_onboarding_profile(timestamptz,timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.can_choose_onboarding_profile(timestamptz,timestamptz) TO service_role;
DO $migration$
DECLARE v_def text; v_old text := 'IF v_user.gender IS NULL AND NOT p_is_next THEN';
BEGIN
 SELECT pg_get_functiondef('public.comprehensive_search_action(bigint,text,text,boolean,bigint)'::regprocedure) INTO v_def;
 IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'Expected onboarding condition missing'; END IF;
 v_def := replace(v_def,v_old,'IF v_user.gender IS NULL AND NOT p_is_next AND v_user.state NOT IN (''chatting'',''waiting'') AND public.can_choose_onboarding_profile(v_user.created_at) THEN');
 v_def := replace(v_def,'-- 5. CEK STATE', $replacement$IF v_user.location IS NULL AND NOT p_is_next AND v_user.state NOT IN ('chatting','waiting') AND public.can_choose_onboarding_profile(v_user.created_at) THEN
    RETURN json_build_object('success',true,'action','needs_location','gender',v_user.gender,'show_tos_notice',v_show_tos_notice);
  END IF;

  -- 5. CEK STATE$replacement$);
 EXECUTE v_def;
END $migration$;
CREATE OR REPLACE FUNCTION public.update_user_gender(p_user_id bigint,p_gender text) RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_user record;
BEGIN
 IF p_gender NOT IN ('cowok','cewek') OR p_gender IS NULL THEN RETURN json_build_object('success',false,'error','invalid_gender'); END IF;
 SELECT created_at,location INTO v_user FROM public.telegram_users WHERE id=p_user_id FOR UPDATE;
 IF NOT FOUND THEN RETURN json_build_object('success',false,'error','user_not_found'); END IF;
 IF NOT public.can_choose_onboarding_profile(v_user.created_at) THEN RETURN json_build_object('success',false,'error','profile_deferred'); END IF;
 UPDATE public.telegram_users SET gender=p_gender WHERE id=p_user_id AND gender IS DISTINCT FROM p_gender;
 RETURN json_build_object('success',true,'needs_location',v_user.location IS NULL);
END $$;
CREATE OR REPLACE FUNCTION public.update_user_location(p_user_id bigint,p_location text) RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_created timestamptz;
BEGIN
 IF p_location IS NULL OR length(trim(p_location))=0 OR length(p_location)>100 THEN RETURN json_build_object('success',false,'error','invalid_location'); END IF;
 SELECT created_at INTO v_created FROM public.telegram_users WHERE id=p_user_id FOR UPDATE;
 IF NOT FOUND THEN RETURN json_build_object('success',false,'error','user_not_found'); END IF;
 IF NOT public.can_choose_onboarding_profile(v_created) THEN RETURN json_build_object('success',false,'error','profile_deferred'); END IF;
 UPDATE public.telegram_users SET location=p_location WHERE id=p_user_id AND location IS DISTINCT FROM p_location;
 RETURN json_build_object('success',true);
END $$;
REVOKE ALL ON FUNCTION public.update_user_gender(bigint,text), public.update_user_location(bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.update_user_gender(bigint,text), public.update_user_location(bigint,text) TO service_role;