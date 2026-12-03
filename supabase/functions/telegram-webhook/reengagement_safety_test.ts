import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { safeReengagementBudget } from '../_shared/reengagement-policy.ts';

Deno.test('batas aman siang maksimal 40 penerima', () => {
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T11:00:00+07:00')).batch, 40);
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T18:59:59+07:00')).batch, 40);
});

Deno.test('jam sibuk 19–22 WIB maksimal 20 tanpa lonjakan penutup', () => {
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T19:00:00+07:00')).batch, 20);
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T21:59:59+07:00')).batch, 20);
});

Deno.test('batas aman tidak mengizinkan pengiriman di luar jadwal', () => {
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T10:59:59+07:00')).batch, 0);
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T22:00:00+07:00')).batch, 0);
});

Deno.test('anggaran 75 detik menyediakan waktu penyimpanan sebelum batas lama 130 detik', () => {
  assertEquals(safeReengagementBudget(Date.parse('2026-12-03T12:00:00+07:00')).runtimeMs, 75_000);
});