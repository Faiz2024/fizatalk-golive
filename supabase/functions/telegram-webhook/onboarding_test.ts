import { assertEquals, assert } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { canChooseProfile, PROFILE_ONBOARDING_DELAY_MS } from '../_shared/onboarding-policy.ts';
import { handleTelegramWebhook } from './handler.ts';
import { telegramWebhookSecret } from '../_shared/telegram-webhook-auth.ts';
import { clearServiceClientsForTests } from '../_shared/service-client.ts';
import { clearButtonClicksForTests } from '../_shared/button-debounce.ts';

Deno.test('profil baru tersedia tepat setelah 24 jam, bukan pergantian tanggal WIB', () => {
  assertEquals(PROFILE_ONBOARDING_DELAY_MS, 86_400_000);
  const created = '2026-12-04T23:59:00+07:00';
  assertEquals(canChooseProfile(created, Date.parse('2026-12-05T00:01:00+07:00')), false);
  assertEquals(canChooseProfile(created, Date.parse(created) + 86_399_999), false);
  assertEquals(canChooseProfile(created, Date.parse(created) + 86_400_000), true);
  assertEquals(canChooseProfile(null), false);
});

Deno.test('alur pengguna baru: start tidak meminta profil, tombol mencari memakai RPC tanpa menulis gender palsu', async () => {
  const originalFetch = globalThis.fetch;
  const names = ['TELEGRAM_BOT_TOKEN', 'SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY'];
  const saved = names.map(name => Deno.env.get(name));
  const token = '123:test-onboarding';
  Deno.env.set(names[0], token);
  Deno.env.set(names[1], 'https://onboarding.example.invalid');
  Deno.env.set(names[2], 'test-service-key');
  clearServiceClientsForTests();
  clearButtonClicksForTests();
  const calls: Array<{ path: string; body: any }> = [];
  let user: any = null;
  globalThis.fetch = (async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const body = init?.body ? JSON.parse(String(init.body)) : null;
    calls.push({ path: url.pathname, body });
    let result: any;
    if (url.hostname === 'api.telegram.org') result = { ok: true, result: { message_id: 1 } };
    else if (url.pathname.endsWith('/get_chat_envelope')) result = { user };
    else if (url.pathname.endsWith('/telegram_users') && init?.method === 'POST') {
      user = { ...body, gender: null, location: null, created_at: new Date().toISOString() };
      result = null;
    } else if (url.pathname.endsWith('/telegram_users')) result = user;
    else if (url.pathname.endsWith('/comprehensive_search_action')) result = { success: true, matched: false };
    else throw new Error(`Unexpected test request: ${url.pathname}`);
    return new Response(JSON.stringify(result), { status: 200, headers: { 'Content-Type': 'application/json' } });
  }) as typeof fetch;
  try {
    const headers = { 'X-Telegram-Bot-Api-Secret-Token': await telegramWebhookSecret(token) };
    const from = { id: 990001, first_name: 'Onboarding Test' };
    const response = await handleTelegramWebhook(new Request('http://localhost/webhook', {
      method: 'POST', headers,
      body: JSON.stringify({ message: { message_id: 1, from, chat: { id: from.id }, text: '/start' } }),
    }));
    assertEquals(response.status, 200);
    assertEquals(user.gender, null);
    assertEquals(user.location, null);
    assertEquals(calls.some(call => call.path.endsWith('/update_user_gender')), false);
    // The actual welcome button is used to reconstruct the next step, not a guessed callback.
    const welcome = calls.find(call => call.body?.reply_markup?.inline_keyboard?.[0]?.[0]?.callback_data === 'search_partner');
    assert(welcome);
    const callback = welcome.body.reply_markup.inline_keyboard[0][0].callback_data;
    const searchResponse = await handleTelegramWebhook(new Request('http://localhost/webhook', {
      method: 'POST', headers,
      body: JSON.stringify({ callback_query: { id: 'onboarding-search', from, data: callback, message: { message_id: 1, chat: { id: from.id } } } }),
    }));
    assertEquals(searchResponse.status, 200);
    assertEquals(calls.filter(call => call.path.endsWith('/comprehensive_search_action')).length, 1);
    assertEquals(user.gender, null);
    assertEquals(user.location, null);
  } finally {
    globalThis.fetch = originalFetch;
    clearServiceClientsForTests();
    names.forEach((name, i) => { const value = saved[i]; if (value === undefined) Deno.env.delete(name); else Deno.env.set(name, value); });
  }
});