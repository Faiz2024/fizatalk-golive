export const REENGAGEMENT_BATCH = 40;
export const REENGAGEMENT_PACING_MS = 1500;
export const REENGAGEMENT_BLOCKED_AT = '2099-12-31T00:00:00+07:00';

/** Must match RPC caps and the two-minute WIB delivery schedule. */
export function safeReengagementBudget(now = Date.now()): { batch: number; runtimeMs: number } {
  const hour = new Date(now + 7 * 3600_000).getUTCHours();
  if (hour < 11 || hour >= 22) return { batch: 0, runtimeMs: 75_000 };
  return { batch: hour >= 19 ? 20 : 40, runtimeMs: 75_000 };
}

export function reengagementWindow(now = Date.now()): boolean {
  const hour = new Date(now + 7 * 3600_000).getUTCHours();
  return hour >= 11 && hour < 22;
}

export function privateBotMembership(update: any): { userId: number; blocked: boolean } | null {
  const event = update?.my_chat_member;
  if (event?.chat?.type !== 'private') return null;
  const status = event.new_chat_member?.status;
  if (status !== 'kicked' && status !== 'member') return null;
  const userId = event.chat.id;
  if (!Number.isSafeInteger(userId) || userId <= 0) return null;
  return { userId, blocked: status === 'kicked' };
}

/** One sender, bounded runtime; rate limits/transport errors stop the batch. */
export async function runReengagementDrip<T>(
  users: T[],
  send: (user: T) => Promise<boolean>,
  wait: (ms: number) => Promise<void> = (ms) => new Promise(resolve => setTimeout(resolve, ms)),
  now: () => number = Date.now,
  deadline = now() + 75_000,
): Promise<number> {
  const limit = safeReengagementBudget(now()).batch;
  let processed = 0;
  for (const user of users.slice(0, limit)) {
    // Reserve 10 seconds for Telegram and 5 seconds for completion/checkpoints.
    if (now() >= deadline - 15_000 || !reengagementWindow(now())) break;
    const keepGoing = await send(user);
    processed++;
    if (!keepGoing) break;
    if (processed < users.length) await wait(REENGAGEMENT_PACING_MS);
  }
  return processed;
}

/** Pick a random template among least-sent candidates while avoiding the user's previous template. */
export function pickBalancedReengagementTemplate<T extends { key: string }>(
  templates: T[],
  sentCounts: ReadonlyMap<string, number>,
  lastTemplateKey?: string | null,
  random: () => number = Math.random,
): T {
  if (templates.length === 0) throw new Error('Re-engagement templates cannot be empty');
  const filtered = lastTemplateKey ? templates.filter(t => t.key !== lastTemplateKey) : templates;
  const candidates = filtered.length > 0 ? filtered : templates;
  let minCount = Infinity;
  for (const template of candidates) {
    const count = sentCounts.get(template.key) ?? 0;
    if (count < minCount) minCount = count;
  }
  const leastSent = candidates.filter(t => (sentCounts.get(t.key) ?? 0) === minCount);
  const idx = Math.min(leastSent.length - 1, Math.floor(Math.max(0, random()) * leastSent.length));
  return leastSent[idx] ?? leastSent[0];
}