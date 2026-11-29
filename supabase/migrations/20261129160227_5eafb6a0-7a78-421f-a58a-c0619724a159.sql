-- 1. Indeks parsial case-insensitive pada username untuk pencarian cepat admin (/ban, /unban)
CREATE INDEX IF NOT EXISTS idx_telegram_users_username_lower
  ON public.telegram_users (lower(username))
  WHERE username IS NOT NULL;

-- 2. Perbaiki admin_set_user_block agar /unban menuntaskan semua flag kunci & sanksi
CREATE OR REPLACE FUNCTION public.admin_set_user_block(
  p_target text,
  p_action text,
  p_admin_id bigint,
  p_reason text DEFAULT NULL::text,
  p_duration text DEFAULT 'perm'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET "TimeZone" TO 'Asia/Jakarta'
AS $function$
DECLARE
  u telegram_users;
  t text := trim(COALESCE(p_target, ''));
  partner bigint;
BEGIN
  IF p_action NOT IN ('ban', 'unban') OR t = '' OR p_duration NOT IN ('perm', 'temp') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_input');
  END IF;

  IF t ~ '^-?[0-9]+$' THEN
    SELECT * INTO u FROM telegram_users WHERE id = t::bigint FOR UPDATE;
  ELSE
    SELECT * INTO u
    FROM telegram_users
    WHERE lower(username) = lower(ltrim(t, '@'))
    ORDER BY last_active DESC
    LIMIT 1
    FOR UPDATE;
  END IF;

  IF u.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'user_not_found');
  END IF;

  PERFORM set_config('fiza.admin_override', 'on', true);

  IF p_action = 'ban' THEN
    partner := CASE WHEN u.state = 'chatting' THEN u.partner_id END;
    IF p_duration = 'temp' THEN
      UPDATE telegram_users SET state = 'idle', partner_id = NULL WHERE id = u.id;
      IF partner IS NOT NULL THEN
        UPDATE telegram_users SET state = 'idle', partner_id = NULL WHERE id = partner AND partner_id = u.id;
      END IF;
      DELETE FROM waiting_queue WHERE user_id = u.id;
      INSERT INTO blocked_users (user_id, username, first_name, reason, blocked_message, is_active, blocked_at, is_unblockable)
      VALUES (
        u.id, u.username, u.first_name, 'admin_temp',
        left(COALESCE(NULLIF(trim(p_reason), ''), 'Pelanggaran ketentuan layanan'), 500),
        true, clock_timestamp(), false
      )
      ON CONFLICT (user_id) DO UPDATE SET
        is_active = true,
        blocked_at = clock_timestamp(),
        unblocked_at = NULL,
        unblocked_by = NULL,
        reason = EXCLUDED.reason,
        blocked_message = EXCLUDED.blocked_message,
        is_unblockable = EXCLUDED.is_unblockable,
        username = EXCLUDED.username,
        first_name = EXCLUDED.first_name;
      RETURN jsonb_build_object(
        'success', true,
        'user_id', u.id,
        'username', u.username,
        'first_name', u.first_name,
        'partner_id', partner,
        'duration', 'temp',
        'blocked_until', clock_timestamp() + interval '14 days'
      );
    END IF;

    UPDATE telegram_users SET moderation_state = 'permanent', state = 'idle', partner_id = NULL WHERE id = u.id;
    IF partner IS NOT NULL THEN
      UPDATE telegram_users SET state = 'idle', partner_id = NULL WHERE id = partner AND partner_id = u.id;
    END IF;
    DELETE FROM waiting_queue WHERE user_id = u.id;
    INSERT INTO blocked_users (user_id, username, first_name, reason, blocked_message, is_active, blocked_at, is_unblockable)
    VALUES (
      u.id, u.username, u.first_name, 'admin_command',
      left(COALESCE(NULLIF(trim(p_reason), ''), 'Pelanggaran ketentuan layanan'), 500),
      true, clock_timestamp(), false
    )
    ON CONFLICT (user_id) DO UPDATE SET
      is_active = true,
      blocked_at = clock_timestamp(),
      unblocked_at = NULL,
      unblocked_by = NULL,
      reason = EXCLUDED.reason,
      blocked_message = EXCLUDED.blocked_message,
      is_unblockable = EXCLUDED.is_unblockable,
      username = EXCLUDED.username,
      first_name = EXCLUDED.first_name;
    RETURN jsonb_build_object(
      'success', true,
      'user_id', u.id,
      'username', u.username,
      'first_name', u.first_name,
      'partner_id', partner,
      'duration', 'perm'
    );
  END IF;

  -- Unban tuntas: lepas blokir, tolak review pending, dan reset seluruh flag sanksi/kunci
  UPDATE blocked_users
  SET is_active = false, unblocked_at = now(), unblocked_by = p_admin_id
  WHERE user_id = u.id AND is_active;

  UPDATE moderation_reviews
  SET status = 'rejected', resolved_at = now(), resolved_by = p_admin_id
  WHERE reported_id = u.id AND status = 'pending';

  UPDATE telegram_users
  SET moderation_state = 'normal',
      penalty_points = 0,
      spam_warnings = 0,
      spam_warning_until = NULL,
      shadowban_until = NULL,
      negative_reports_count = 0,
      unacknowledged_reports_count = 0,
      conduct_agreement_pending = false,
      report_lock_until = NULL,
      sanction_violation = NULL,
      sanction_level = 0,
      sanction_lock_count = 0,
      sanction_counted_since = clock_timestamp()
  WHERE id = u.id;

  RETURN jsonb_build_object('success', true, 'user_id', u.id, 'username', u.username, 'first_name', u.first_name);
END;
$function$;

-- 3. Perbaiki trigger clear_sanctions_on_unblock agar juga membersihkan report_lock_until & sanction_violation
CREATE OR REPLACE FUNCTION public.clear_sanctions_on_unblock()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF OLD.is_active IS TRUE AND NEW.is_active IS NOT TRUE THEN
    UPDATE telegram_users
    SET penalty_points = 0,
        spam_warnings = 0,
        spam_warning_until = NULL,
        unacknowledged_reports_count = 0,
        negative_reports_count = 0,
        shadowban_until = NULL,
        conduct_agreement_pending = false,
        report_lock_until = NULL,
        sanction_violation = NULL,
        sanction_counted_since = clock_timestamp()
    WHERE id = NEW.user_id;
  END IF;
  RETURN NEW;
END;
$function$;

-- 4. Perbaiki comprehensive_search_action: reset partner_id = NULL saat masuk waiting & auto-purge zombie waiting
CREATE OR REPLACE FUNCTION public.comprehensive_search_action(
  p_user_id bigint,
  p_username text DEFAULT NULL::text,
  p_first_name text DEFAULT NULL::text,
  p_is_next boolean DEFAULT false,
  p_target_partner_id bigint DEFAULT NULL::bigint
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user RECORD;
  v_partner_id BIGINT := NULL;
  v_old_partner_id BIGINT := NULL;
  v_is_premium BOOLEAN;
  v_my_gender TEXT;
  v_my_target_gender TEXT;
  v_my_target_location TEXT;
  v_my_location TEXT;
  v_candidate RECORD;
  v_candidate_is_premium BOOLEAN;
  v_candidate_target_gender TEXT;
  v_candidate_target_location TEXT;
  v_i_satisfied_gender BOOLEAN;
  v_candidate_satisfied_gender BOOLEAN;
  v_i_satisfied_location BOOLEAN;
  v_candidate_satisfied_location BOOLEAN;
  v_penalty_points INTEGER;
  v_reputation_status TEXT;
  v_reputation_message TEXT;
  v_old_partner_promo JSON;
  v_chat_ended BOOLEAN := FALSE;
  v_should_check_channel BOOLEAN := FALSE;
  v_needs_gender BOOLEAN := FALSE;
  v_is_new_user BOOLEAN := FALSE;
  v_last_active_updated BOOLEAN := FALSE;
  v_is_blocked BOOLEAN := FALSE;
  v_blocked_message TEXT := NULL;
  v_max_history INT := 50;
  v_partner_premium_until TIMESTAMPTZ;
  v_blocked_until TIMESTAMPTZ;
  v_blocked_at TIMESTAMPTZ;
  v_unacknowledged_reports_count INT := 0;
  v_show_tos_notice BOOLEAN := FALSE;
  v_photo_on BOOLEAN := FALSE;
  v_photo_count INT := 0;
  v_today DATE := (NOW() AT TIME ZONE 'Asia/Jakarta')::date;
BEGIN
  IF EXISTS (SELECT 1 FROM public.telegram_users WHERE id=p_user_id AND moderation_state<>'normal') THEN
    RETURN json_build_object('success',false,'action','show_blocked','error','moderation_hold','blocked_message','Akun dibatasi untuk peninjauan admin. Hubungi @FizaTalkCS. Pembayaran tidak membuka pembatasan.');
  END IF;

  -- 1. UPSERT USER
  SELECT id, username, first_name, last_active, gender, state, partner_id,
         premium_until, target_gender, location, target_location,
         COALESCE(penalty_points, 0) as penalty_points, created_at, last_partners, is_channel_member,
         COALESCE(unacknowledged_reports_count, 0) as unacknowledged_reports_count,
         COALESCE(tos_version_seen, 0) as tos_version_seen
  INTO v_user
  FROM telegram_users
  WHERE id = p_user_id;

  IF v_user IS NULL THEN
    INSERT INTO telegram_users (id, username, first_name, last_active, state)
    VALUES (p_user_id, p_username, p_first_name, NOW(), 'idle');
    v_is_new_user := TRUE;
    v_last_active_updated := TRUE;
    v_needs_gender := TRUE;

    SELECT id, username, first_name, last_active, gender, state, partner_id,
           premium_until, target_gender, location, target_location,
           COALESCE(penalty_points, 0) as penalty_points, created_at, last_partners, is_channel_member,
           COALESCE(unacknowledged_reports_count, 0) as unacknowledged_reports_count,
           COALESCE(tos_version_seen, 0) as tos_version_seen
    INTO v_user
    FROM telegram_users
    WHERE id = p_user_id;
  ELSE
    DECLARE
      v_needs_update BOOLEAN := FALSE;
    BEGIN
      IF (v_user.username IS DISTINCT FROM p_username) OR
         (v_user.first_name IS DISTINCT FROM p_first_name) THEN
         v_needs_update := TRUE;
      END IF;
      IF v_user.last_active::DATE < CURRENT_DATE THEN
        v_last_active_updated := TRUE;
        v_needs_update := TRUE;
      END IF;
      IF v_needs_update THEN
        IF v_last_active_updated THEN
          UPDATE telegram_users SET username = p_username, first_name = p_first_name, last_active = NOW() WHERE id = p_user_id;
        ELSE
          UPDATE telegram_users SET username = p_username, first_name = p_first_name WHERE id = p_user_id;
        END IF;
      END IF;
    END;
  END IF;

  -- 1b. TOS NOTICE SEKALI PAKAI
  IF COALESCE(v_user.tos_version_seen, 0) < 1 THEN
    v_show_tos_notice := TRUE;
    UPDATE telegram_users SET tos_version_seen = 1 WHERE id = p_user_id AND tos_version_seen < 1;
  END IF;

  -- 1c. SANKSI LAPORAN BERTINGKAT
  IF EXISTS(SELECT 1 FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason IN ('report_stage2','report_stage3','admin_temp') AND blocked_at<=now()-interval '14 days') THEN
    PERFORM set_config('fiza.admin_override','on',true);
    UPDATE blocked_users SET is_active=false, unblocked_at=now() WHERE user_id=p_user_id AND is_active AND reason IN ('report_stage2','report_stage3','admin_temp') AND blocked_at<=now()-interval '14 days';
  END IF;
  UPDATE telegram_users SET conduct_agreement_pending=false WHERE id=p_user_id AND conduct_agreement_pending AND COALESCE(report_lock_until,now())<=now();
  IF EXISTS(SELECT 1 FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='report_stage3') THEN
    RETURN json_build_object('success',false,'error','report_permanent','violation',(SELECT sanction_violation FROM public.telegram_users WHERE id=p_user_id),'blocked_until',(SELECT blocked_at+interval '14 days' FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='report_stage3'));
  END IF;
  IF EXISTS(SELECT 1 FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='report_stage2') THEN
    RETURN json_build_object('success',false,'error','report_stage2','violation',(SELECT sanction_violation FROM public.telegram_users WHERE id=p_user_id),'blocked_until',(SELECT blocked_at+interval '14 days' FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='report_stage2'));
  END IF;
  IF EXISTS(SELECT 1 FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='admin_temp') THEN
    RETURN json_build_object('success',false,'error','admin_temp_block','blocked_until',(SELECT blocked_at+interval '14 days' FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='admin_temp'),'blocked_message',(SELECT blocked_message FROM blocked_users WHERE user_id=p_user_id AND is_active AND reason='admin_temp'));
  END IF;
  IF EXISTS(SELECT 1 FROM telegram_users WHERE id=p_user_id AND conduct_agreement_pending) THEN
    RETURN json_build_object('success',false,'error','report_lock','violation',(SELECT sanction_violation FROM public.telegram_users WHERE id=p_user_id));
  END IF;

  -- 2. CEK BLOKIR PERMANEN (dengan auto-expire 3 hari)
  SELECT blocked_at INTO v_blocked_at
  FROM blocked_users
  WHERE user_id = p_user_id AND is_active = TRUE
  ORDER BY blocked_at DESC
  LIMIT 1;

  IF v_blocked_at IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.blocked_users WHERE user_id=p_user_id AND is_active AND NOT is_unblockable) OR v_blocked_at + INTERVAL '3 days' > NOW() THEN
      SELECT blocked_message INTO v_blocked_message FROM blocked_users WHERE user_id = p_user_id AND is_active = TRUE LIMIT 1;
      v_is_blocked := TRUE;
      v_blocked_until := v_blocked_at + INTERVAL '3 days';
    ELSE
      UPDATE blocked_users SET is_active = FALSE, unblocked_at = NOW() WHERE user_id = p_user_id AND is_active = TRUE;
      UPDATE telegram_users SET penalty_points = 0 WHERE id = p_user_id;
      v_is_blocked := FALSE;
      v_user.penalty_points := 0;
    END IF;
  END IF;

  IF v_is_blocked THEN
    RETURN json_build_object(
      'success', false,
      'action', 'show_blocked',
      'error', 'user_blocked',
      'blocked_message', v_blocked_message,
      'blocked_until', v_blocked_until
    );
  END IF;

  -- 3. CEK CHANNEL JOIN (dinonaktifkan untuk menekan churn)
  v_should_check_channel := FALSE;

  -- 4. CEK GENDER
  IF v_user.gender IS NULL AND NOT p_is_next THEN
    v_needs_gender := TRUE;
    RETURN json_build_object('success', true, 'action', 'needs_gender', 'should_check_channel', v_should_check_channel, 'is_new_user', v_is_new_user, 'show_tos_notice', v_show_tos_notice);
  END IF;

  -- 5. CEK STATE
  IF v_user.state = 'chatting' AND NOT p_is_next THEN
    RETURN json_build_object('success', true, 'action', 'already_chatting', 'partner_id', v_user.partner_id, 'should_check_channel', v_should_check_channel, 'show_tos_notice', v_show_tos_notice);
  END IF;

  IF v_user.state = 'waiting' AND NOT p_is_next THEN
    IF v_user.partner_id IS NULL AND EXISTS (SELECT 1 FROM waiting_queue WHERE user_id = p_user_id) THEN
      RETURN json_build_object('success', true, 'action', 'already_in_queue', 'should_check_channel', v_should_check_channel, 'show_tos_notice', v_show_tos_notice);
    ELSE
      DELETE FROM waiting_queue WHERE user_id = p_user_id;
      UPDATE telegram_users SET state = 'idle', partner_id = NULL WHERE id = p_user_id;
    END IF;
  END IF;

  -- 6. CEK REPUTASI
  v_penalty_points := 0;
  v_is_premium := v_user.premium_until IS NOT NULL AND v_user.premium_until > NOW();
  v_unacknowledged_reports_count := v_user.unacknowledged_reports_count;

  IF v_unacknowledged_reports_count > 0 THEN
    UPDATE telegram_users SET unacknowledged_reports_count = 0 WHERE id = p_user_id;
  END IF;

  v_reputation_status := 'good';
  v_reputation_message := NULL;

  -- 7. HANDLE NEXT (END CHAT)
  IF p_is_next AND v_user.state = 'chatting' AND v_user.partner_id IS NOT NULL THEN
    v_old_partner_id := v_user.partner_id;
    UPDATE telegram_users
    SET state = 'idle',
        partner_id = NULL,
        chat_end_count = COALESCE(chat_end_count, 0) + 1
    WHERE id = p_user_id;

    IF FOUND THEN
      UPDATE telegram_users
      SET state = 'idle',
          partner_id = NULL,
          chat_end_count = COALESCE(chat_end_count, 0) + 1
      WHERE id = v_old_partner_id;

      DELETE FROM waiting_queue WHERE user_id IN (p_user_id, v_old_partner_id);
      v_chat_ended := TRUE;
      SELECT public.handle_end_chat_promo_logic(v_old_partner_id) INTO v_old_partner_promo;
    END IF;
  END IF;

  IF p_is_next AND v_chat_ended THEN
    DECLARE
       v_my_promo JSON;
    BEGIN
       SELECT public.handle_end_chat_promo_logic(p_user_id) INTO v_my_promo;
       IF v_my_promo->>'should_send' = 'true' THEN
          RETURN json_build_object(
             'success', true, 'action', 'show_promo', 'chat_ended', true,
             'old_partner_id', v_old_partner_id, 'old_partner_promo', v_old_partner_promo,
             'show_tos_notice', v_show_tos_notice,
             'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count)
          );
       END IF;
    END;
  END IF;

  -- Soft invite channel
  IF NOT v_is_premium AND public.check_channel_invite_eligibility(p_user_id) THEN
    RETURN json_build_object('success', true, 'action', 'show_channel_invite', 'should_send_channel_invite', true,
      'chat_ended', v_chat_ended, 'old_partner_id', v_old_partner_id, 'old_partner_promo', v_old_partner_promo,
      'show_tos_notice', v_show_tos_notice,
      'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count));
  END IF;

  IF v_should_check_channel THEN
      RETURN json_build_object(
         'success', true, 'action', 'needs_channel_check', 'should_check_channel', true,
         'chat_ended', v_chat_ended, 'old_partner_id', v_old_partner_id, 'old_partner_promo', v_old_partner_promo,
         'show_tos_notice', v_show_tos_notice,
         'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count)
      );
  END IF;

  -- 7a. Aktif kembali otomatis setelah reset harian WIB
  UPDATE telegram_users SET profile_photo_enabled=true, photo_auto_disabled=false
   WHERE id=p_user_id AND photo_auto_disabled AND NOT profile_photo_enabled
     AND (photo_match_daily_date IS NULL OR photo_match_daily_date < v_today);

  -- 7b. MODE FOTO PROFIL (batas harian WIB untuk non-Premium)
  SELECT COALESCE(profile_photo_enabled,false) AND is_face_verified AND profile_photo_file_id IS NOT NULL,
         CASE WHEN photo_match_daily_date = v_today THEN photo_match_daily_count ELSE 0 END
    INTO v_photo_on, v_photo_count FROM telegram_users WHERE id = p_user_id;
  IF NOT v_photo_on THEN
    UPDATE telegram_users SET profile_photo_enabled=false WHERE id=p_user_id AND profile_photo_enabled;
  END IF;
  IF v_photo_on AND NOT v_is_premium AND v_photo_count >= 50 THEN
    UPDATE telegram_users SET profile_photo_enabled=false, photo_auto_disabled=true, state='idle', partner_id=NULL WHERE id=p_user_id;
    DELETE FROM waiting_queue WHERE user_id=p_user_id;
    RETURN json_build_object('success',true,'matched',false,'action','photo_quota_exceeded',
      'chat_ended',v_chat_ended,'old_partner_id',v_old_partner_id,'old_partner_promo',v_old_partner_promo,
      'should_check_channel',v_should_check_channel,'show_tos_notice',v_show_tos_notice,
      'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count));
  END IF;

  -- 8. CARI PARTNER (LOGIKA MATCHING)
  v_my_gender := v_user.gender;
  IF v_is_premium THEN
    v_my_target_gender := v_user.target_gender;
    v_my_target_location := v_user.target_location;
  ELSE
    v_my_target_gender := 'semua';
    v_my_target_location := 'semua';
  END IF;
  v_my_location := v_user.location;

  FOR v_candidate IN
    SELECT
      wq.user_id as candidate_id,
      tu.gender as candidate_gender,
      tu.target_gender as candidate_target_gender,
      tu.location as candidate_location,
      tu.target_location as candidate_target_location,
      tu.premium_until as candidate_premium_until,
      tu.state as candidate_state,
      tu.partner_id as candidate_partner_id,
      tu.last_partners as candidate_last_partners,
      (COALESCE(tu.profile_photo_enabled,false) AND tu.is_face_verified AND tu.profile_photo_file_id IS NOT NULL) as candidate_photo_on
    FROM waiting_queue wq
    JOIN telegram_users tu ON tu.id = wq.user_id
    WHERE wq.user_id != p_user_id
    ORDER BY wq.joined_at ASC
    FOR UPDATE OF wq SKIP LOCKED
  LOOP
    IF v_candidate.candidate_state != 'waiting' OR v_candidate.candidate_partner_id IS NOT NULL THEN
      DELETE FROM waiting_queue WHERE user_id = v_candidate.candidate_id;
      IF v_candidate.candidate_state = 'waiting' THEN
        UPDATE telegram_users
        SET state = 'idle', partner_id = NULL
        WHERE id = v_candidate.candidate_id AND state = 'waiting';
      END IF;
      CONTINUE;
    END IF;

    IF v_user.last_partners IS NOT NULL AND v_candidate.candidate_id = ANY(v_user.last_partners) THEN
        CONTINUE;
    END IF;
    IF v_candidate.candidate_last_partners IS NOT NULL AND p_user_id = ANY(v_candidate.candidate_last_partners) THEN
        CONTINUE;
    END IF;

    v_candidate_is_premium := v_candidate.candidate_premium_until IS NOT NULL AND v_candidate.candidate_premium_until > NOW();

    IF v_candidate_is_premium THEN
      v_candidate_target_gender := v_candidate.candidate_target_gender;
      v_candidate_target_location := v_candidate.candidate_target_location;
    ELSE
      v_candidate_target_gender := 'semua';
      v_candidate_target_location := 'semua';
    END IF;

    v_i_satisfied_gender := TRUE;
    IF v_my_target_gender IS NOT NULL AND v_my_target_gender != 'semua' THEN
      IF v_candidate.candidate_gender IS NULL OR v_candidate.candidate_gender != v_my_target_gender THEN v_i_satisfied_gender := FALSE; END IF;
    END IF;

    v_candidate_satisfied_gender := TRUE;
    IF v_candidate_target_gender IS NOT NULL AND v_candidate_target_gender != 'semua' THEN
      IF v_my_gender IS NULL OR v_my_gender != v_candidate_target_gender THEN v_candidate_satisfied_gender := FALSE; END IF;
    END IF;

    v_i_satisfied_location := TRUE;
    IF v_my_target_location IS NOT NULL AND v_my_target_location != 'semua' THEN
      IF v_candidate.candidate_location IS NULL OR v_candidate.candidate_location != v_my_target_location THEN v_i_satisfied_location := FALSE; END IF;
    END IF;

    v_candidate_satisfied_location := TRUE;
    IF v_candidate_target_location IS NOT NULL AND v_candidate_target_location != 'semua' THEN
      IF v_my_location IS NULL OR v_my_location != v_candidate_target_location THEN v_candidate_satisfied_location := FALSE; END IF;
    END IF;

    IF v_i_satisfied_gender AND v_candidate_satisfied_gender AND v_i_satisfied_location AND v_candidate_satisfied_location THEN
      v_partner_id := v_candidate.candidate_id;
      v_partner_premium_until := v_candidate.candidate_premium_until;
      EXIT;
    END IF;
  END LOOP;

  -- 9. PROSES HASIL
  IF v_partner_id IS NOT NULL THEN
    UPDATE telegram_users
    SET state = 'chatting',
        partner_id = v_partner_id,
        last_partners = CASE
            WHEN v_partner_id IN (5920746214, 7168897972) THEN last_partners
            ELSE (ARRAY[v_partner_id] || COALESCE(last_partners, ARRAY[]::bigint[]))[1:v_max_history]
        END
    WHERE id = p_user_id;

    UPDATE telegram_users
    SET state = 'chatting',
        partner_id = p_user_id,
        last_partners = CASE
            WHEN p_user_id IN (5920746214, 7168897972) THEN last_partners
            ELSE (ARRAY[p_user_id] || COALESCE(last_partners, ARRAY[]::bigint[]))[1:v_max_history]
        END
    WHERE id = v_partner_id;

    DELETE FROM waiting_queue WHERE user_id = v_partner_id;

    IF v_photo_on THEN
      UPDATE telegram_users
      SET photo_match_daily_count = CASE WHEN photo_match_daily_date = v_today THEN photo_match_daily_count + 1 ELSE 1 END,
          photo_match_daily_date = v_today
      WHERE id IN (p_user_id, v_partner_id) AND (premium_until IS NULL OR premium_until <= NOW());
    END IF;

    RETURN json_build_object(
      'success', true,
      'matched', true,
      'partner_id', v_partner_id,
      'partner_premium_until', v_partner_premium_until,
      'action', 'notify_both',
      'chat_ended', v_chat_ended,
      'old_partner_id', v_old_partner_id,
      'old_partner_promo', v_old_partner_promo,
      'should_check_channel', v_should_check_channel,
      'show_tos_notice', v_show_tos_notice,
      'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count)
    );
  ELSE
    INSERT INTO waiting_queue (user_id, joined_at) VALUES (p_user_id, NOW()) ON CONFLICT (user_id) DO UPDATE SET joined_at = NOW();
    UPDATE telegram_users SET state = 'waiting', partner_id = NULL WHERE id = p_user_id;

    RETURN json_build_object(
      'success', true,
      'matched', false,
      'partner_id', NULL,
      'action', 'wait_in_queue',
      'chat_ended', v_chat_ended,
      'old_partner_id', v_old_partner_id,
      'old_partner_promo', v_old_partner_promo,
      'should_check_channel', v_should_check_channel,
      'show_tos_notice', v_show_tos_notice,
      'reputation', json_build_object('status', v_reputation_status, 'message', v_reputation_message, 'penalty_points', v_penalty_points, 'report_warnings_to_show', v_unacknowledged_reports_count)
    );
  END IF;
END;
$function$;

-- 5. Perbaiki find_and_pair_partner (konsistensi partner_id = NULL)
CREATE OR REPLACE FUNCTION public.find_and_pair_partner(p_user_id bigint)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user RECORD;
  v_candidate RECORD;
  v_partner_id BIGINT := NULL;
  v_is_premium BOOLEAN;
  v_candidate_is_premium BOOLEAN;
  v_my_gender TEXT;
  v_my_target_gender TEXT;
  v_my_location TEXT;
  v_my_target_location TEXT;
  v_candidate_target_gender TEXT;
  v_candidate_target_location TEXT;
  v_i_satisfied_gender BOOLEAN;
  v_candidate_satisfied_gender BOOLEAN;
  v_i_satisfied_location BOOLEAN;
  v_candidate_satisfied_location BOOLEAN;
  v_max_history INT := 25;
BEGIN
  SELECT
    gender, target_gender, location, target_location,
    premium_until, state, partner_id, last_partners
  INTO v_user
  FROM telegram_users
  WHERE id = p_user_id
  FOR UPDATE;

  IF v_user IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'user_not_found');
  END IF;

  IF v_user.state = 'chatting' OR v_user.partner_id IS NOT NULL THEN
    RETURN json_build_object('success', false, 'error', 'user_already_chatting', 'partner_id', v_user.partner_id);
  END IF;

  v_is_premium := v_user.premium_until IS NOT NULL AND v_user.premium_until > NOW();
  v_my_gender := v_user.gender;
  v_my_location := v_user.location;

  IF v_is_premium THEN
    v_my_target_gender := v_user.target_gender;
    v_my_target_location := v_user.target_location;
  ELSE
    v_my_target_gender := 'semua';
    v_my_target_location := 'semua';
  END IF;

  FOR v_candidate IN
    SELECT
      wq.user_id as candidate_id,
      tu.gender as candidate_gender,
      tu.target_gender as candidate_target_gender,
      tu.location as candidate_location,
      tu.target_location as candidate_target_location,
      tu.premium_until as candidate_premium_until,
      tu.state as candidate_state,
      tu.partner_id as candidate_partner_id,
      tu.last_partners as candidate_last_partners
    FROM waiting_queue wq
    JOIN telegram_users tu ON tu.id = wq.user_id
    WHERE wq.user_id != p_user_id
    ORDER BY wq.joined_at ASC
    FOR UPDATE OF wq SKIP LOCKED
  LOOP
    IF v_candidate.candidate_state != 'waiting' OR v_candidate.candidate_partner_id IS NOT NULL THEN
      DELETE FROM waiting_queue WHERE user_id = v_candidate.candidate_id;
      IF v_candidate.candidate_state = 'waiting' THEN
        UPDATE telegram_users
        SET state = 'idle', partner_id = NULL
        WHERE id = v_candidate.candidate_id AND state = 'waiting';
      END IF;
      CONTINUE;
    END IF;

    IF v_user.last_partners IS NOT NULL AND v_candidate.candidate_id = ANY(v_user.last_partners) THEN
      CONTINUE;
    END IF;
    IF v_candidate.candidate_last_partners IS NOT NULL AND p_user_id = ANY(v_candidate.candidate_last_partners) THEN
      CONTINUE;
    END IF;

    v_candidate_is_premium := v_candidate.candidate_premium_until IS NOT NULL AND v_candidate.candidate_premium_until > NOW();
    IF v_candidate_is_premium THEN
      v_candidate_target_gender := v_candidate.candidate_target_gender;
      v_candidate_target_location := v_candidate.candidate_target_location;
    ELSE
      v_candidate_target_gender := 'semua';
      v_candidate_target_location := 'semua';
    END IF;

    v_i_satisfied_gender := (v_my_target_gender IS NULL OR v_my_target_gender = 'semua' OR v_candidate.candidate_gender = v_my_target_gender);
    v_candidate_satisfied_gender := (v_candidate_target_gender IS NULL OR v_candidate_target_gender = 'semua' OR v_my_gender = v_candidate_target_gender);
    v_i_satisfied_location := (v_my_target_location IS NULL OR v_my_target_location = 'semua' OR v_candidate.candidate_location = v_my_target_location);
    v_candidate_satisfied_location := (v_candidate_target_location IS NULL OR v_candidate_target_location = 'semua' OR v_my_location = v_candidate_target_location);

    IF v_i_satisfied_gender AND v_candidate_satisfied_gender AND
       v_i_satisfied_location AND v_candidate_satisfied_location THEN
      v_partner_id := v_candidate.candidate_id;
      EXIT;
    END IF;
  END LOOP;

  IF v_partner_id IS NOT NULL THEN
    UPDATE telegram_users
    SET state = 'chatting',
        partner_id = v_partner_id,
        last_partners = CASE
          WHEN v_partner_id IN (5920746214, 7168897972) THEN last_partners
          ELSE (ARRAY[v_partner_id] || COALESCE(last_partners, ARRAY[]::bigint[]))[1:v_max_history]
        END
    WHERE id = p_user_id;

    UPDATE telegram_users
    SET state = 'chatting',
        partner_id = p_user_id,
        last_partners = CASE
          WHEN p_user_id IN (5920746214, 7168897972) THEN last_partners
          ELSE (ARRAY[p_user_id] || COALESCE(last_partners, ARRAY[]::bigint[]))[1:v_max_history]
        END
    WHERE id = v_partner_id;

    DELETE FROM waiting_queue WHERE user_id = v_partner_id;
    RETURN json_build_object('success', true, 'status', 'matched', 'partner_id', v_partner_id);
  ELSE
    INSERT INTO waiting_queue (user_id, joined_at) VALUES (p_user_id, NOW())
    ON CONFLICT (user_id) DO UPDATE SET joined_at = NOW();

    UPDATE telegram_users SET state = 'waiting', partner_id = NULL WHERE id = p_user_id;
    RETURN json_build_object('success', true, 'status', 'waiting', 'partner_id', NULL);
  END IF;
END;
$function$;

-- 6. Sempurnakan cleanup_zombie_states (search_path aman + hapus sisa waiting_queue)
CREATE OR REPLACE FUNCTION public.cleanup_zombie_states()
RETURNS TABLE(waiting_fixed integer, chatting_fixed integer, idle_fixed integer, total_fixed integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
SET "TimeZone" TO 'Asia/Jakarta'
AS $function$
DECLARE
  v_waiting INT := 0;
  v_chatting INT := 0;
  v_idle INT := 0;
BEGIN
  -- 0. Hapus entry stale di waiting_queue yang status user-nya bukan waiting atau punya partner_id
  DELETE FROM waiting_queue wq
  USING telegram_users u
  WHERE u.id = wq.user_id
    AND (u.state != 'waiting' OR u.partner_id IS NOT NULL);

  -- 1. Reset state waiting yang tidak valid
  WITH w AS (
    UPDATE telegram_users u
    SET state = 'idle', partner_id = NULL
    WHERE u.state = 'waiting'
      AND (
        u.partner_id IS NOT NULL
        OR NOT EXISTS (SELECT 1 FROM waiting_queue wq WHERE wq.user_id = u.id)
      )
    RETURNING u.id
  )
  SELECT COUNT(*) INTO v_waiting FROM w;

  -- 2. Reset chat asimetris
  WITH c AS (
    UPDATE telegram_users u
    SET state = 'idle', partner_id = NULL
    WHERE u.state = 'chatting'
      AND (
        u.partner_id IS NULL
        OR NOT EXISTS (
          SELECT 1 FROM telegram_users p
          WHERE p.id = u.partner_id
            AND p.state = 'chatting'
            AND p.partner_id = u.id
        )
      )
    RETURNING u.id
  )
  SELECT COUNT(*) INTO v_chatting FROM c;

  -- 3. Reset residu partner_id pada akun idle
  WITH i AS (
    UPDATE telegram_users u
    SET partner_id = NULL
    WHERE u.state = 'idle' AND u.partner_id IS NOT NULL
    RETURNING u.id
  )
  SELECT COUNT(*) INTO v_idle FROM i;

  RETURN QUERY SELECT v_waiting, v_chatting, v_idle, (v_waiting + v_chatting + v_idle);
END;
$function$;

REVOKE ALL ON FUNCTION public.cleanup_zombie_states() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_zombie_states() TO service_role;

-- 7. Jadwalkan pembersihan zombie periodik setiap 1 jam (idempotent)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-zombie-states') THEN
    PERFORM cron.unschedule('cleanup-zombie-states');
  END IF;
  PERFORM cron.schedule('cleanup-zombie-states', '0 * * * *', 'SELECT * FROM public.cleanup_zombie_states()');
END $$;

-- 8. Jalankan pembersihan zombie satu kali saat migrasi
SELECT * FROM public.cleanup_zombie_states();