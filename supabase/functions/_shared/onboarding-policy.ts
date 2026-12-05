// Elapsed 24 hours, not a change of calendar date at midnight WIB.
export const PROFILE_ONBOARDING_DELAY_MS = 24 * 60 * 60 * 1000;

export function canChooseProfile(createdAt: string | null | undefined, now = Date.now()): boolean {
  if (!createdAt) return false;
  const created = Date.parse(createdAt);
  return Number.isFinite(created) && now - created >= PROFILE_ONBOARDING_DELAY_MS;
}

export const ONBOARDING_WELCOME = '👋 <b>Selamat datang di FizaTalk!</b>\n\nDengan melanjutkan pencarian partner, kamu menyatakan berusia <b>minimal 18 tahun</b> serta telah membaca, memahami, dan menyetujui <b>Ketentuan Layanan</b> (/rules atau /tos). Ketentuan dan sanksi berlaku untuk semua pengguna, termasuk Premium.';
export const ONBOARDING_SEARCH_KEYBOARD = {
  inline_keyboard: [[{ text: '🔍 Cari Partner', style: 'primary', callback_data: 'search_partner' }]],
};