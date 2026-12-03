import { assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  pickBalancedReengagementTemplate,
  privateBotMembership,
  reengagementWindow,
  runReengagementDrip,
} from '../_shared/reengagement-policy.ts';
import { handleBotMembership } from '../_shared/bot-membership.ts';

const event = (status: string) => ({ my_chat_member: {
  from: { id: 123 }, chat: { id: 5435916992, type: 'private' },
  new_chat_member: { status },
} });
const noon = Date.parse('2026-11-28T12:00:00+07:00');

Deno.test('blokir menargetkan pemilik private chat, bukan pelaku event', () => {
  assertEquals(privateBotMembership(event('kicked')), { userId: 5435916992, blocked: true });
});
Deno.test('buka blokir kembali menjadi membership normal', () => {
  assertEquals(privateBotMembership(event('member')), { userId: 5435916992, blocked: false });
});
Deno.test('membership grup tidak memblokir akun pengguna', () => {
  const update = event('kicked'); update.my_chat_member.chat.type = 'group';
  assertEquals(privateBotMembership(update), null);
});
Deno.test('jadwal dimulai tepat 11 WIB', () => {
  assertEquals(reengagementWindow(Date.parse('2026-11-28T10:59:59+07:00')), false);
  assertEquals(reengagementWindow(Date.parse('2026-11-28T11:00:00+07:00')), true);
});
Deno.test('jadwal berakhir tepat 22 WIB', () => {
  assertEquals(reengagementWindow(Date.parse('2026-11-28T21:59:59+07:00')), true);
  assertEquals(reengagementWindow(Date.parse('2026-11-28T22:00:00+07:00')), false);
});
Deno.test('maksimal 40 penerima per putaran dinamis', async () => {
  let count = 0;
  const processed = await runReengagementDrip(Array.from({ length: 100 }), async () => { count++; return true; }, async () => {}, () => noon);
  assertEquals(count, 40); assertEquals(processed, 40);
});
Deno.test('pengiriman tunggal berjeda 1,5 detik', async () => {
  const waits: number[] = []; const sent: number[] = [];
  await runReengagementDrip([1,2,3], async (id) => { sent.push(id); return true; }, async (ms) => { waits.push(ms); }, () => noon);
  assertEquals(sent, [1,2,3]); assertEquals(waits, [1500,1500]);
});
Deno.test('rate limit menghentikan sisa batch tanpa burst ulang', async () => {
  const sent: number[] = [];
  const processed = await runReengagementDrip([1,2,3], async id => { sent.push(id); return false; }, async () => {}, () => noon);
  assertEquals(processed, 1); assertEquals(sent, [1]);
});
Deno.test('anggaran 75 detik dengan cadangan 15 detik menghentikan batch', async () => {
  let time = noon; let sent = 0;
  await runReengagementDrip([1,2], async () => { sent++; time += 60_000; return true; }, async () => {}, () => time);
  assertEquals(sent, 1);
});
Deno.test('membership memakai satu RPC dan hanya memberi tahu partner yang dilepas', async () => {
  const calls: unknown[] = []; const notified: number[] = [];
  await handleBotMembership(event('kicked'), { rpc: (name: string, args: unknown) => {
    calls.push([name,args]); return Promise.resolve({ data: { changed: true, partner_id: 42 }, error: null });
  } }, async id => { notified.push(id); });
  assertEquals(calls, [['set_bot_membership', { p_user_id: 5435916992, p_blocked: true }]]);
  assertEquals(notified, [42]);
});
Deno.test('event duplikat tidak mengirim pemberitahuan partner lagi', async () => {
  let sent = 0;
  await handleBotMembership(event('kicked'), { rpc: () => Promise.resolve({ data: { changed: false }, error: null }) }, async () => { sent++; });
  assertEquals(sent, 0);
});
Deno.test('kegagalan membership tidak mengirim notifikasi seolah berhasil', async () => {
  let sent = 0;
  await assertRejects(() => handleBotMembership(event('kicked'), { rpc: () => Promise.resolve({ error: new Error('busy') }) }, async () => { sent++; }));
  assertEquals(sent, 0);
});
Deno.test('pemilihan template merata di satu batch untuk 4 jenis', () => {
  const templates = [{ key: 'a' }, { key: 'b' }, { key: 'c' }, { key: 'd' }];
  const counts = new Map<string, number>();
  let seed = 0.13;
  const rng = () => { seed = (seed * 7 + 0.19) % 1; return seed; };
  for (let i = 0; i < 40; i++) {
    const chosen = pickBalancedReengagementTemplate(templates, counts, null, rng);
    counts.set(chosen.key, (counts.get(chosen.key) ?? 0) + 1);
  }
  assertEquals(counts.get('a'), 10);
  assertEquals(counts.get('b'), 10);
  assertEquals(counts.get('c'), 10);
  assertEquals(counts.get('d'), 10);
});
Deno.test('pengguna tidak mendapat template yang sama dua kali berturut-turut', () => {
  const templates = [{ key: 'a' }, { key: 'b' }, { key: 'c' }, { key: 'd' }];
  const counts = new Map<string, number>([['a', 0], ['b', 3], ['c', 3], ['d', 3]]);
  const chosen = pickBalancedReengagementTemplate(templates, counts, 'a', () => 0);
  assertEquals(chosen.key !== 'a', true);
});
Deno.test('pemilihan acak memecah seri ketika jumlah kirim sama', () => {
  const templates = [{ key: 'a' }, { key: 'b' }, { key: 'c' }, { key: 'd' }];
  const counts = new Map<string, number>();
  assertEquals(pickBalancedReengagementTemplate(templates, counts, null, () => 0.01).key, 'a');
  assertEquals(pickBalancedReengagementTemplate(templates, counts, null, () => 0.99).key, 'd');
});
Deno.test('fallback ke satu-satunya template jika hanya ada satu kandidat', () => {
  const chosen = pickBalancedReengagementTemplate([{ key: 'only' }], new Map(), 'only', () => 0);
  assertEquals(chosen.key, 'only');
});