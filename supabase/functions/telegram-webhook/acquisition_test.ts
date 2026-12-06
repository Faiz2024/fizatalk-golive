import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { handleAcquisitionCallback, validAcquisitionSource } from '../_shared/acquisition-policy.ts';

Deno.test('sumber hanya menerima lima pilihan yang disetujui', () => {
  for (const source of ['tiktok', 'telegram', 'friend', 'instagram_x', 'other']) {
    assertEquals(validAcquisitionSource(source), true);
  }
  for (const source of ['', 'admin', 'TikTok', 'tiktok:other']) assertEquals(validAcquisitionSource(source), false);
});

Deno.test('pilihan sumber memakai satu RPC dan mengubah pesan; klik ulang mempertahankan jawaban pertama', async () => {
  let source: string | null = null;
  const calls: string[] = [];
  const db = { rpc: (_name: string, body: any) => {
    calls.push('rpc'); source ??= body.p_source;
    return Promise.resolve({ data: { success: true, source }, error: null });
  } };
  const call = (method: string) => { calls.push(method); return Promise.resolve({ ok: true }); };
  const query = { id: 'source', from: { id: 99001 }, message: { message_id: 1, chat: { id: 99001 } }, data: 'acq:telegram' };
  assertEquals((await handleAcquisitionCallback(query, db, call, () => new Response('error'))).status, 200);
  assertEquals(source, 'telegram');
  assertEquals(calls, ['answerCallbackQuery', 'rpc', 'editMessageText']);
  await handleAcquisitionCallback({ ...query, data: 'acq:other' }, db, call, () => new Response('error'));
  assertEquals(source, 'telegram');
});

Deno.test('sumber tidak valid atau tombol dari chat lain tidak menyentuh database', async () => {
  let writes = 0;
  const db = { rpc: () => { writes++; return Promise.resolve({ data: { success: true } }); } };
  const call = () => Promise.resolve({ ok: true });
  for (const query of [
    { from: { id: 99001 }, message: { chat: { id: 99001 } }, data: 'acq:admin' },
    { from: { id: 99001 }, message: { chat: { id: 99002 } }, data: 'acq:tiktok' },
  ]) await handleAcquisitionCallback(query, db, call, () => new Response('error'));
  assertEquals(writes, 0);
});

Deno.test('gagal menyimpan sumber kembali 200 dan tidak menampilkan persetujuan palsu', async () => {
  const calls: string[] = [];
  const response = await handleAcquisitionCallback({ id: 'error', from: { id: 99001 },
    message: { message_id: 1, chat: { id: 99001 } }, data: 'acq:friend' },
    { rpc: () => Promise.resolve({ error: { message: 'timeout' } }) },
    (method) => { calls.push(method); return Promise.resolve({ ok: true }); },
    () => new Response('retry', { status: 200 }));
  assertEquals(response.status, 200);
  assertEquals(calls, ['answerCallbackQuery']);
});