CREATE POLICY "Service role manages reengagement template stats"
ON public.reengagement_template_daily_stats FOR ALL TO service_role
USING (true) WITH CHECK (true);

CREATE POLICY "Service role manages reengagement agent cycles"
ON public.reengagement_agent_cycles FOR ALL TO service_role
USING (true) WITH CHECK (true);

CREATE POLICY "Service role manages reengagement agent state"
ON public.reengagement_agent_state FOR ALL TO service_role
USING (true) WITH CHECK (true);