import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  loadReengagementTemplates,
  normalizeGeneratedChallengers,
  rankWeeklyTemplates,
  reengagementReviewKeyboard,
  type ReengagementTemplate,
} from '../_shared/reengagement-agent-policy.ts';

const templates: ReengagementTemplate[] = ['a_one', 'b_two', 'c_three', 'd_four'].map((key) => ({
  key, text: `Teks panjang untuk ${key}`, buttonText: 'Cari Partner', fileId: `file_${key}`,
}));

Deno.test('dua template dengan CTR aktual tertinggi dipertahankan', () => {
  const result = rankWeeklyTemplates(templates, [
    { key: 'a_one', sent: 1000, clicks: 90, uniqueClicks: 90, ctr: 9 },
    { key: 'b_two', sent: 1000, clicks: 240, uniqueClicks: 220, ctr: 22 },
    { key: 'c_three', sent: 1000, clicks: 170, uniqueClicks: 160, ctr: 16 },
    { key: 'd_four', sent: 1000, clicks: 120, uniqueClicks: 110, ctr: 11 },
  ]);
  assertEquals(result.champions.map((item) => item.key).sort(), ['b_two', 'c_three']);
  assertEquals(result.losers.map((item) => item.key).sort(), ['a_one', 'd_four']);
});

Deno.test('CTR dihitung dari pengguna unik dan kirim aktual, bukan total klik', () => {
  const result = rankWeeklyTemplates(templates, [
    { key: 'a_one', sent: 100, clicks: 500, uniqueClicks: 10, ctr: 10 },
    { key: 'b_two', sent: 200, clicks: 30, uniqueClicks: 20, ctr: 10 },
    { key: 'c_three', sent: 100, clicks: 8, uniqueClicks: 8, ctr: 8 },
    { key: 'd_four', sent: 100, clicks: 5, uniqueClicks: 5, ctr: 5 },
  ]);
  assertEquals(result.champions.map((item) => item.key).sort(), ['a_one', 'b_two']);
});

Deno.test('loader menerima empat template aktif dan file_id Telegram', () => {
  const loaded = loadReengagementTemplates({ reengage_active_templates: JSON.stringify(templates) });
  assertEquals(loaded.map((item) => item.key), templates.map((item) => item.key));
  assert(loaded.every((item) => item.fileId.startsWith('file_')));
});

Deno.test('keluaran AI wajib dua draf dan tombol callback menunjuk siklus yang sama', () => {
  const cycleId = crypto.randomUUID();
  const drafts = normalizeGeneratedChallengers({ challengers: [1, 2].map((index) => ({
    text: `{first_name}, yuk kembali mencari teman ngobrol baru dan menikmati percakapan seru ${index}.`,
    button_text: `Mulai Chat ${index}`,
    image_prompt: 'Ilustrasi kucing oranye yang ramah dengan gelembung obrolan, tanpa tulisan atau logo.',
  })) }, cycleId);
  assertEquals(drafts.length, 2);
  const keyboard = reengagementReviewKeyboard(cycleId);
  assertEquals(keyboard.inline_keyboard[0][0].callback_data, `ra_approve_${cycleId}`);
  assertEquals(keyboard.inline_keyboard[0][1].callback_data, `ra_reject_${cycleId}`);
});
