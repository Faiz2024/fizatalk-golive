DO $migration$
DECLARE v_job bigint; v_command text;
BEGIN
  SELECT jobid,command INTO v_job,v_command FROM cron.job WHERE jobname='reengage-inactive-users';
  IF v_job IS NULL OR position('/functions/v1/reengage-users' in v_command)=0 THEN RAISE EXCEPTION 'Expected re-engagement scheduler not found'; END IF;
  IF v_command !~ 'body[[:space:]]*:=' THEN RAISE EXCEPTION 'Unexpected scheduler request shape'; END IF;
  IF v_command !~ 'timeout_milliseconds' THEN
    v_command:=regexp_replace(v_command,'(body[[:space:]]*:=)',E'timeout_milliseconds := 90000, \\1');
  ELSE
    v_command:=regexp_replace(v_command,'timeout_milliseconds[[:space:]]*:=[[:space:]]*[0-9]+','timeout_milliseconds := 90000');
  END IF;
  PERFORM cron.alter_job(v_job,schedule:='*/2 4-14 * * *',command:=v_command,active:=true);
END $migration$;