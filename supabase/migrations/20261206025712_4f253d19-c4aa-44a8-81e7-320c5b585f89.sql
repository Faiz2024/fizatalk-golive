ALTER TABLE public.telegram_users ADD COLUMN acquisition_source text, ADD COLUMN acquisition_pending boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.register_onboarding_start(p_user_id bigint, p_first_name text, p_username text DEFAULT NULL, p_referrer_id bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public SET timezone = 'Asia/Jakarta' AS $fn$
DECLARE v_user public.telegram_users%ROWTYPE; v_new boolean := false;
BEGIN
  IF p_user_id IS NULL OR p_user_id <= 0 OR p_first_name IS NULL OR length(p_first_name) > 255 OR length(p_username) > 64 THEN
    RETURN jsonb_build_object('success',false,'error','invalid_input');
  END IF;
  SELECT * INTO v_user FROM public.telegram_users WHERE id=p_user_id;
  IF NOT FOUND THEN
    INSERT INTO public.telegram_users(id,first_name,username,state,coins,tos_version_seen,acquisition_pending)
    VALUES(p_user_id,p_first_name,p_username,'idle',0,0,true)
    ON CONFLICT(id) DO NOTHING;
    v_new := FOUND;
    IF v_new AND p_referrer_id IS NOT NULL AND p_referrer_id > 0 AND p_referrer_id <> p_user_id THEN
      PERFORM public.register_referral(p_user_id,p_referrer_id);
    END IF;
    SELECT * INTO v_user FROM public.telegram_users WHERE id=p_user_id;
  END IF;
  RETURN jsonb_build_object('success',true,'is_new',v_new,'user',jsonb_build_object(
    'id',v_user.id,'gender',v_user.gender,'location',v_user.location,'created_at',v_user.created_at,
    'acquisition_pending',v_user.acquisition_pending,'acquisition_source',v_user.acquisition_source));
END $fn$;
REVOKE ALL ON FUNCTION public.register_onboarding_start(bigint,text,text,bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_onboarding_start(bigint,text,text,bigint) TO service_role;

CREATE OR REPLACE FUNCTION public.set_acquisition_source(p_user_id bigint,p_source text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public SET timezone = 'Asia/Jakarta' AS $fn$
DECLARE v_source text; v_changed boolean;
BEGIN
  IF p_user_id IS NULL OR p_user_id <= 0 OR p_source IS NULL OR p_source NOT IN ('tiktok','telegram','friend','instagram_x','other') THEN
    RETURN jsonb_build_object('success',false,'error','invalid_source');
  END IF;
  UPDATE public.telegram_users SET acquisition_source=p_source,acquisition_pending=false,tos_version_seen=GREATEST(tos_version_seen,1)
  WHERE id=p_user_id AND acquisition_pending AND acquisition_source IS NULL RETURNING acquisition_source INTO v_source;
  v_changed := FOUND;
  IF NOT v_changed THEN
    SELECT acquisition_source INTO v_source FROM public.telegram_users WHERE id=p_user_id;
    IF v_source IS NULL THEN RETURN jsonb_build_object('success',false,'error','not_pending'); END IF;
  END IF;
  RETURN jsonb_build_object('success',true,'changed',v_changed,'source',v_source);
END $fn$;
REVOKE ALL ON FUNCTION public.set_acquisition_source(bigint,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_acquisition_source(bigint,text) TO service_role;