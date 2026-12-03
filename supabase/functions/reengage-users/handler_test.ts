import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { handleReengageUsers } from './handler.ts';
import { clearServiceClientsForTests } from '../_shared/service-client.ts';

Deno.test('checkpoint setiap 10 hasil dan foto memakai file_id tersimpan', async () => {
  const originalFetch = globalThis.fetch;
  const originalNow = Date.now;
  const names = ['SUPABASE_URL','SUPABASE_SERVICE_ROLE_KEY','TELEGRAM_BOT_TOKEN'];
  const originalEnv = names.map(name => Deno.env.get(name));
  Date.now = () => Date.parse('2026-12-04T12:00:00+07:00');
  Deno.env.set('SUPABASE_URL','https://reengagement.example.invalid');
  Deno.env.set('SUPABASE_SERVICE_ROLE_KEY','test-only-not-a-real-key');
  Deno.env.set('TELEGRAM_BOT_TOKEN','test-only-not-a-real-token');
  const users = Array.from({length:12}, (_,i) => ({id:1000+i,first_name:'Test',prev_sent_at:null,
    claimed_at:'2026-12-04T05:00:00+00:00',last_active:'2026-11-30T05:00:00+00:00'}));
  const batchSizes: number[]=[]; let sends=0;
  globalThis.fetch = (async (input,init) => {
    const url=String(input); const payload=init?.body ? JSON.parse(String(init.body)) : null;
    let response: unknown;
    if(url.includes('/bot_settings')) response=['cute_pleading_cat','mysterious_gift_box','grumpy_cute_cat','social_match_hearts']
      .map(key=>({key:`reengage_file_id_${key}`,value:`cached-${key}`}));
    else if(url.endsWith('/claim_reengagement_drip')) response=users;
    else if(url.endsWith('/sendPhoto')) {
      assertEquals(payload.photo.startsWith('cached-'),true);
      sends++; response={ok:true,result:{message_id:sends}};
    } else if(url.endsWith('/finish_reengagement_batch')) {
      batchSizes.push(payload.p_results.length);
      if(batchSizes.length===1) assertEquals(sends,10);
      response=null;
    } else throw new Error('Unexpected request');
    return new Response(JSON.stringify(response),{headers:{'Content-Type':'application/json'}});
  }) as typeof fetch;
  try {
    clearServiceClientsForTests();
    const response=await handleReengageUsers(new Request('https://bot.example.invalid/reengage-users',{
      method:'POST',headers:{Authorization:'Bearer test-only-not-a-real-key'},body:'{}'}));
    assertEquals(response.status,200); assertEquals((await response.json()).sent,12);
    assertEquals(batchSizes,[10,2]);
  } finally {
    globalThis.fetch=originalFetch;Date.now=originalNow;clearServiceClientsForTests();
    names.forEach((name,i)=>{ const value=originalEnv[i]; if(value===undefined) Deno.env.delete(name); else Deno.env.set(name,value); });
  }
});

Deno.test('alur reengagement: claim, kirim, 403, simpan hasil; 429 menghentikan sisa tanpa chaining', async () => {
  const originalFetch = globalThis.fetch;
  const originalNow = Date.now;
  const names = ['SUPABASE_URL','SUPABASE_SERVICE_ROLE_KEY','TELEGRAM_BOT_TOKEN'];
  const originalEnv = names.map(name => Deno.env.get(name));
  let now = Date.parse('2026-11-28T12:00:00+07:00');
  Date.now = () => now;
  Deno.env.set('SUPABASE_URL','https://reengagement.example.invalid');
  Deno.env.set('SUPABASE_SERVICE_ROLE_KEY','test-only-not-a-real-key');
  Deno.env.set('TELEGRAM_BOT_TOKEN','test-only-not-a-real-token');
  let mode = 'success';
  const calls: string[] = []; const sends: number[] = []; const batches: any[][] = [];
  const users = [1,2,3].map(id => ({ id, first_name: 'Test', prev_sent_at: null,
    claimed_at: '2026-11-28T05:00:00+00:00',last_active: '2026-11-24T05:00:00+00:00' }));
  globalThis.fetch = (async (input, init) => {
    const url = String(input); calls.push(url.split('/').pop() ?? '');
    const payload = init?.body ? JSON.parse(String(init.body)) : null;
    let response: unknown;
    if (url.includes('/bot_settings')) response = [];
    else if (url.endsWith('/claim_reengagement_drip')) {
      assertEquals(payload,{ p_limit: null }); response = mode==='success' ? users.slice(0,2) : users;
    } else if (url.endsWith('/finish_reengagement_batch')) { batches.push(payload.p_results); response = null; }
    else if (url.endsWith('/sendPhoto')) {
      sends.push(payload.chat_id);
      response = mode==='rate_limit'
        ? { ok: false,error_code: 429,parameters:{ retry_after:120 } }
        : payload.chat_id===1 ? { ok: true,result:{ message_id:77 } } : { ok:false,error_code:403 };
    } else throw new Error('Unexpected outgoing request');
    return new Response(JSON.stringify(response),{ headers:{'Content-Type':'application/json'} });
  }) as typeof fetch;
  const request = () => new Request('https://bot.example.invalid/reengage-users',{
    method:'POST',headers:{ Authorization:'Bearer test-only-not-a-real-key' },body:'{}',
  });
  try {
    clearServiceClientsForTests();
    const response = await handleReengageUsers(request());
    assertEquals(response.status,200);
    assertEquals((await response.json()).sent,1);
    assertEquals(sends,[1,2]);
    assertEquals(batches[0].map(r=>r.status),['sent','blocked']);
    assertEquals(batches[0][0].claimed_at,users[0].claimed_at);
    assertEquals(batches[0][0].message_id,77);
    mode='rate_limit'; now+=600_000;
    const limited = await handleReengageUsers(request());
    assertEquals(limited.status,200);
    assertEquals((await limited.json()).errors,1);
    assertEquals(sends,[1,2,1]);
    assertEquals(batches[1].map(r=>r.status),['error','unattempted','unattempted']);
    assertEquals(batches[1][0].retry_after,120);
    const before=calls.length;
    const paused=await handleReengageUsers(request());
    assertEquals((await paused.json()).skipped,'busy_or_quiet_hours');
    assertEquals(calls.length,before);
    assertEquals(calls.filter(call=>call==='claim_reengagement_drip').length,2);
  } finally {
    globalThis.fetch=originalFetch; Date.now=originalNow; clearServiceClientsForTests();
    names.forEach((name,i)=>{ const value=originalEnv[i]; if(value===undefined) Deno.env.delete(name); else Deno.env.set(name,value); });
  }
});

Deno.test('handler reengagement menghindari pengulangan template dan menjaga distribusi merata', async () => {
  const originalFetch = globalThis.fetch;
  const originalNow = Date.now;
  const names = ['SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY', 'TELEGRAM_BOT_TOKEN'];
  const originalEnv = names.map(name => Deno.env.get(name));
  Date.now = () => Date.parse('2026-11-28T13:00:00+07:00');
  Deno.env.set('SUPABASE_URL', 'https://reengagement.example.invalid');
  Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', 'test-only-not-a-real-key');
  Deno.env.set('TELEGRAM_BOT_TOKEN', 'test-only-not-a-real-token');
  const users = [
    { id: 101, first_name: 'A', prev_sent_at: null, claimed_at: '2026-11-28T06:00:00+00:00', last_active: '2026-11-24T05:00:00+00:00', last_reengagement_template: 'cute_pleading_cat' },
    { id: 102, first_name: 'B', prev_sent_at: null, claimed_at: '2026-11-28T06:00:00+00:00', last_active: '2026-11-24T05:00:00+00:00', last_reengagement_template: null },
    { id: 103, first_name: 'C', prev_sent_at: null, claimed_at: '2026-11-28T06:00:00+00:00', last_active: '2026-11-24T05:00:00+00:00', last_reengagement_template: null },
    { id: 104, first_name: 'D', prev_sent_at: null, claimed_at: '2026-11-28T06:00:00+00:00', last_active: '2026-11-24T05:00:00+00:00', last_reengagement_template: null },
  ];
  const batches: any[][] = [];
  globalThis.fetch = (async (input, init) => {
    const url = String(input);
    const payload = init?.body ? JSON.parse(String(init.body)) : null;
    let response: unknown;
    if (url.includes('/bot_settings')) response = [];
    else if (url.endsWith('/claim_reengagement_drip')) response = users;
    else if (url.endsWith('/finish_reengagement_batch')) { batches.push(payload.p_results); response = null; }
    else if (url.endsWith('/sendPhoto')) response = { ok: true, result: { message_id: payload.chat_id } };
    else throw new Error(`Unexpected outgoing request: ${url}`);
    return new Response(JSON.stringify(response), { headers: { 'Content-Type': 'application/json' } });
  }) as typeof fetch;
  try {
    clearServiceClientsForTests();
    const response = await handleReengageUsers(new Request('https://bot.example.invalid/reengage-users', {
      method: 'POST',
      headers: { Authorization: 'Bearer test-only-not-a-real-key' },
      body: '{}',
    }));
    assertEquals(response.status, 200);
    const sent = batches[0];
    assertEquals(sent.length, 4);
    assertEquals(sent[0].template_key !== 'cute_pleading_cat', true);
    assertEquals(new Set(sent.map(item => item.template_key)).size, 4);
  } finally {
    globalThis.fetch = originalFetch;
    Date.now = originalNow;
    clearServiceClientsForTests();
    names.forEach((name, i) => {
      const value = originalEnv[i];
      if (value === undefined) Deno.env.delete(name);
      else Deno.env.set(name, value);
    });
  }
});