DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cleanup-zombie-states') THEN
    PERFORM cron.unschedule('cleanup-zombie-states');
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.cleanup_zombie_states();