DO $$
DECLARE
  v_user bigint := -976300001;
  v_today date := (now() AT TIME ZONE 'Asia/Jakarta')::date;
  v_before public.reengagement_daily_stats%ROWTYPE;
  v_had_daily boolean;
  v_count integer;
BEGIN
  SELECT * INTO v_before FROM public.reengagement_daily_stats WHERE date = v_today;
  v_had_daily := FOUND;

  INSERT INTO public.telegram_users(id, first_name, state, last_active)
  VALUES (v_user, 'Agent Metric Test', 'idle', now());

  PERFORM public.finish_reengagement_batch(jsonb_build_array(jsonb_build_object(
    'id', v_user,
    'status', 'sent',
    'message_id', 1,
    'template_key', '__agent_metric_test__',
    'claimed_at', NULL,
    'last_active', now()
  )));

  SELECT sent_count INTO v_count
  FROM public.reengagement_template_daily_stats
  WHERE date = v_today AND template_key = '__agent_metric_test__';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'Pencatatan template aktual gagal: %', COALESCE(v_count, -1);
  END IF;

  DELETE FROM public.reengagement_template_daily_stats WHERE date = v_today AND template_key = '__agent_metric_test__';
  DELETE FROM public.telegram_users WHERE id = v_user;

  IF v_had_daily THEN
    UPDATE public.reengagement_daily_stats SET
      sent_count = v_before.sent_count,
      sent_7d = v_before.sent_7d,
      updated_at = v_before.updated_at
    WHERE date = v_today;
  ELSE
    DELETE FROM public.reengagement_daily_stats WHERE date = v_today;
  END IF;
END $$;