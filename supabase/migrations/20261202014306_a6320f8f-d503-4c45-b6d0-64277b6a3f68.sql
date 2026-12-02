DO $patch$
DECLARE v_definition text; v_old text; v_new text;
BEGIN
  v_definition := pg_get_functiondef('public.claim_reengagement_drip(integer)'::regprocedure);
  v_old := $old$          AND t.last_active >= v_now - interval '4 days'
        ORDER BY t.last_active DESC, t.id DESC$old$;
  v_new := $new$          AND t.last_active >= v_now - interval '4 days'
          AND (t.last_reengagement_sent_at IS NULL OR t.last_reengagement_sent_at <= v_now - interval '7 days')
          AND t.moderation_state = 'normal'
          AND NOT EXISTS (SELECT 1 FROM public.blocked_users b WHERE b.user_id = t.id AND b.is_active)
        ORDER BY t.last_active DESC, t.id DESC$new$;
  IF position(v_old IN v_definition) = 0 THEN RAISE EXCEPTION 'Fresh priority patch target missing'; END IF;
  EXECUTE replace(v_definition, v_old, v_new);
END $patch$;