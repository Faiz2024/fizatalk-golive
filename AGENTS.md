# Architecture rules

- Keep Pakasir wire contracts in `supabase/functions/_shared/pakasir.ts`, separate from product fulfillment, so API migrations cannot change product rules.
- Store Pakasir v2 provider transaction IDs in the existing gateway-reference field and retain compact prefixed order IDs for product routing; this avoids schema changes and preserves legacy invoice recognition.
- Authenticate Pakasir payments with a server-side status lookup bound to the stored transaction, order, and charge; require the webhook secret for v2, because callback fields alone are not proof of payment.
- Keep contextual report navigation and validation in shared report modules; execute sanctions and review decisions atomically through service-role-only RPCs to minimize database round trips.
- Validate moderation administrators against the configured CS identity or live Telegram group administrator membership; message location alone does not authorize a decision.
- Protect pending/permanent moderation at database state and unblock boundaries; payment fulfillment must never bypass these controls.
- Keep suspected child sexual material as restricted references rather than automatically redistributing media; request safe explanatory evidence for review.
- Derive Telegram webhook authentication from the bot credential in one shared helper and register the same secret with Telegram; reject forged updates before database access.
- Filter partner photos through the shared visibility policy in pairing notifications for both search and reconnect; reuse the existing batch query to avoid additional database calls.
- Keep HTTP handlers independent from Supabase and Railway entrypoints so both runtimes execute the same bot logic without parallel implementations.
- Deploy the Railway bot through the root Dockerfile with repository-root context; keep the legacy railway/Dockerfile identical so builder detection never depends on website sources.
- Keep database concurrency and total queue/request deadlines in the shared service client; count only HTTP 502/503/504 toward its circuit breaker, so local timeouts cannot disable all bot traffic.
- Keep channel AI generation and scheduled work in the Supabase `channel-agent` function; Telegram handlers only queue work and require explicit admin approval before channel posting, so AI latency and credentials stay outside the P2P chat path.

- Keep re-engagement daily quotas and fresh-inactive priority in the atomic claim RPC using cached WIB aggregates, bounded cursor scans and leases; the shared sender respects the same batch cap and timestamp-guarded completion to avoid blasts and stale writes.
- Keep re-engagement eligibility at +3 days, then +5 days while inactive up to 16 days, then +8 days; freeze daily targets from 5/8-day rolling send history, synchronize caps with the two-minute WIB schedule, and persist recoverable claims plus ten-result checkpoints to prevent bursts, stranded claims and duplicate counts.
- Keep weekly re-engagement AI generation in `reengagement-agent` with database leases and daily per-template delivery aggregates; this bounds AI work and avoids per-message analytics rows.
- Process private bot membership in a service-role-only atomic RPC without changing moderation fields; unblocking the bot must never lift sanctions.
- Set idle-transaction safeguards on application connection roles rather than the managed database; new pooled connections inherit the safety limit.

- Keep the deferred-profile age gate in the search and profile-update RPCs, mirrored by the shared onboarding policy; use elapsed hours and preserve unknown gender/location rather than inventing matching attributes.
- Register first-start acquisition surveys and referral attribution in one service-role-only RPC; save the first valid source atomically and exempt existing users, avoiding extra reads and repeat writes.
- Keep gender-specific re-engagement copy in `_shared/reengagement-gender-copy.ts` as text overrides of existing template keys, fetched with one batch gender lookup; this keeps A/B stats per key and avoids changing the claim RPC.
