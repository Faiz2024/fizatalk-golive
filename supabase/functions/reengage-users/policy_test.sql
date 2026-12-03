-- Run through the migration tool. The inner exception rolls back EVERY test write.
DO $$
DECLARE receipts jsonb; n integer; response jsonb; claim_time timestamptz;
BEGIN
  BEGIN
    INSERT INTO public.telegram_users(id,first_name,last_active,state)
    SELECT -900000-g, 'reengagement-test', now()-interval '3 days'-g*interval '1 microsecond','idle'
    FROM generate_series(1,40) g;
    INSERT INTO public.telegram_users(id,first_name,last_active,state)
    SELECT -901000-g, 'reengagement-test', now()-interval '100 days'-g*interval '1 microsecond','idle'
    FROM generate_series(1,10) g;
    INSERT INTO public.telegram_users(id,last_active,state,last_reengagement_sent_at)
    VALUES (-902001,now()-interval '2 days','idle',NULL),
      (-902002,now()-interval '3 days','idle',now()-interval '6 days'),
      (-902003,now()-interval '3 days','idle','2099-12-31T00:00:00+07'),
      (-902004,now()-interval '100 days','idle',now()-interval '13 days');
    INSERT INTO public.bot_settings(key,value) VALUES
      ('reengage_active_claims','[]'),
      ('reengage_drip_lease',(now()-interval '1 second')::text),
      ('reengage_cursor_warm',jsonb_build_object('at',now()-interval '3 days'+interval '1 second','id',9223372036854775807)::text),
      ('reengage_cursor_cold',jsonb_build_object('at',now()-interval '100 days'+interval '1 second','id',9223372036854775807)::text)
    ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value;

    SELECT jsonb_agg(to_jsonb(d)) INTO receipts FROM public.claim_reengagement_drip(40) d;
    IF jsonb_array_length(receipts)<>40 THEN RAISE EXCEPTION 'Expected cap 40'; END IF;
    SELECT count(*) INTO n FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint BETWEEN -900040 AND -900001;
    IF n<>32 THEN RAISE EXCEPTION 'Expected 32 warm users inactive at least 3 days, got %',n; END IF;
    SELECT count(*) INTO n FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint BETWEEN -901010 AND -901001;
    IF n<>8 THEN RAISE EXCEPTION 'Expected 8 users inactive 100 days'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint IN (-902001,-902002,-902003,-902004)) THEN
      RAISE EXCEPTION 'Recent, blocked, or cooldown user was targeted';
    END IF;
    SELECT count(*) INTO n FROM public.claim_reengagement_drip(40);
    IF n<>0 THEN RAISE EXCEPTION 'Lease must prevent overlapping claims'; END IF;

    SELECT last_reengagement_sent_at INTO claim_time FROM public.telegram_users WHERE id=-900001;
    response:=public.set_bot_membership(-900001,true);
    IF NOT (response->>'changed')::boolean THEN RAISE EXCEPTION 'Block event not applied'; END IF;
    IF (SELECT last_reengagement_sent_at<'2099-01-01T00:00:00+07' FROM public.telegram_users WHERE id=-900001) THEN RAISE EXCEPTION 'Missing block sentinel'; END IF;
    PERFORM public.finish_reengagement_batch(jsonb_build_array(jsonb_build_object('id',-900001,'status','error','claimed_at',claim_time)));
    IF (SELECT last_reengagement_sent_at<'2099-01-01T00:00:00+07' FROM public.telegram_users WHERE id=-900001) THEN RAISE EXCEPTION 'Late error overwrote blocked status'; END IF;
    response:=public.set_bot_membership(-900001,true);
    IF (response->>'changed')::boolean THEN RAISE EXCEPTION 'Duplicate event not idempotent'; END IF;
    UPDATE public.telegram_users SET moderation_state='pending_review',sanction_level=3 WHERE id=-900001;
    PERFORM public.set_bot_membership(-900001,false);
    IF (SELECT last_reengagement_sent_at IS NOT NULL OR last_active<>now() OR moderation_state<>'pending_review' OR sanction_level<>3 FROM public.telegram_users WHERE id=-900001) THEN
      RAISE EXCEPTION 'Unblocking must reset inactivity without lifting sanctions';
    END IF;
    PERFORM public.finish_reengagement_batch(jsonb_build_array(jsonb_build_object('id',-900001,'status','blocked','claimed_at',claim_time)));
    IF (SELECT last_reengagement_sent_at IS NOT NULL FROM public.telegram_users WHERE id=-900001) THEN RAISE EXCEPTION 'Late 403 overwrote unblock'; END IF;
    -- Test a successful receipt and Telegram 403 via the real completion RPC.
    PERFORM public.finish_reengagement_batch((SELECT jsonb_agg(r || jsonb_build_object('status',CASE WHEN (r->>'id')::bigint=-900002 THEN 'blocked' ELSE 'sent' END,'message_id',1234)) FROM jsonb_array_elements(receipts) r WHERE (r->>'id')::bigint IN (-900002,-900003)));
    IF (SELECT last_reengagement_sent_at<'2099-01-01T00:00:00+07' FROM public.telegram_users WHERE id=-900002) THEN RAISE EXCEPTION '403 not excluded'; END IF;
    IF (SELECT last_reengagement_message_id<>1234 FROM public.telegram_users WHERE id=-900003) THEN RAISE EXCEPTION 'Sent message not stored'; END IF;

    RAISE EXCEPTION USING ERRCODE='Z0001',MESSAGE='tests_passed_rollback';
  EXCEPTION WHEN SQLSTATE 'Z0001' THEN
    RAISE NOTICE 'All re-engagement database rules passed; every test write rolled back';
  END;
END $$;