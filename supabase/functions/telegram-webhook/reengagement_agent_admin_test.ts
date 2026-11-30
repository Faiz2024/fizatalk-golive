import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { handleReengagementAgentCallback } from '../_shared/reengagement-agent-telegram.ts';

const cycleId = '11111111-1111-4111-8111-111111111111';

Deno.test('non-admin tidak dapat mengaktifkan draf re-engagement', async () => {
  const originalFetch = globalThis.fetch;
  const methods: string[] = [];
  globalThis.fetch = ((input: Request | URL | string) => {
    methods.push(String(input).split('/').pop()!);
    return Promise.resolve(Response.json({ ok: true, result: {} }));
  }) as typeof fetch;
  let rpcCalls = 0;
  try {
    const response = await handleReengagementAgentCallback({
      id: 'forged', from: { id: 42 }, data: `ra_approve_${cycleId}`,
      message: { message_id: 10, chat: { id: 42 }, text: 'draf' },
    }, {
      db: { rpc: () => { rpcCalls++; return Promise.resolve({ data: null, error: null }); } },
      botToken: 'test', adminChatId: '999', onDatabaseError: () => new Response('DB', { status: 500 }),
    });
    assertEquals(response?.status, 200);
    assertEquals(rpcCalls, 0);
    assertEquals(methods, ['answerCallbackQuery']);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test('admin sah mengaktifkan melalui RPC lalu pesan tersemat dilepas', async () => {
  const originalFetch = globalThis.fetch;
  const methods: string[] = [];
  globalThis.fetch = ((input: Request | URL | string) => {
    methods.push(String(input).split('/').pop()!);
    return Promise.resolve(Response.json({ ok: true, result: {} }));
  }) as typeof fetch;
  const rpcCalls: Array<{ name: string; args: any }> = [];
  try {
    await handleReengagementAgentCallback({
      id: 'valid', from: { id: 999 }, data: `ra_approve_${cycleId}`,
      message: { message_id: 10, chat: { id: 999 }, text: 'draf' },
    }, {
      db: { rpc: (name: string, args: any) => {
        rpcCalls.push({ name, args });
        return Promise.resolve({ data: { success: true, status: 'approved' }, error: null });
      } },
      botToken: 'test', adminChatId: '999', onDatabaseError: () => new Response('DB', { status: 500 }),
    });
    assertEquals(rpcCalls, [{
      name: 'resolve_reengagement_agent_cycle',
      args: { p_cycle_id: cycleId, p_admin_id: 999, p_action: 'approve' },
    }]);
    assertEquals(methods, ['answerCallbackQuery', 'editMessageText', 'unpinChatMessage']);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test('penolakan admin tidak memanggil jalur aktivasi lain', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (() => Promise.resolve(Response.json({ ok: true, result: {} }))) as typeof fetch;
  const rpcCalls: Array<{ name: string; args: any }> = [];
  try {
    await handleReengagementAgentCallback({
      id: 'valid', from: { id: 999 }, data: `ra_reject_${cycleId}`,
      message: { message_id: 10, chat: { id: 999 }, text: 'draf' },
    }, {
      db: { rpc: (name: string, args: any) => {
        rpcCalls.push({ name, args });
        return Promise.resolve({ data: { success: true, status: 'rejected' }, error: null });
      } },
      botToken: 'test', adminChatId: '999', onDatabaseError: () => new Response('DB', { status: 500 }),
    });
    assertEquals(rpcCalls.length, 1);
    assertEquals(rpcCalls[0].args.p_action, 'reject');
  } finally {
    globalThis.fetch = originalFetch;
  }
});
