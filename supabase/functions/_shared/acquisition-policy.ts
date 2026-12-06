import { ONBOARDING_SEARCH_KEYBOARD, ONBOARDING_WELCOME } from './onboarding-policy.ts';

export const ACQUISITION_SOURCES = ['tiktok', 'telegram', 'friend', 'instagram_x', 'other'] as const;
export const ACQUISITION_PROMPT = '👋 <b>Selamat datang di FizaTalk!</b>\n\nKamu tahu bot ini dari mana?';
export const ACQUISITION_KEYBOARD = {
  inline_keyboard: [
    [{ text: '📱 TikTok', callback_data: 'acq:tiktok' }],
    [{ text: '📢 Iklan / Channel Telegram', callback_data: 'acq:telegram' }],
    [{ text: '👥 Teman / Rekomendasi', callback_data: 'acq:friend' }],
    [{ text: '📸 Instagram / X (Twitter)', callback_data: 'acq:instagram_x' }],
    [{ text: '🔍 Lainnya / Cari Sendiri', callback_data: 'acq:other' }],
  ],
};

export function validAcquisitionSource(source: string): boolean {
  return ACQUISITION_SOURCES.some(value => value === source);
}

export async function handleAcquisitionCallback(query: any, db: any,
  call: (method: string, body: any) => Promise<any>, onDatabaseError: () => Response): Promise<Response> {
  // Only private bot messages belonging to the actor may be edited.
  if (!query.message || query.message.chat.id !== query.from.id ||
      !validAcquisitionSource(query.data.slice(4))) return new Response('OK');
  call('answerCallbackQuery', { callback_query_id: query.id }).catch(() => {});
  const { data, error } = await db.rpc('set_acquisition_source', {
    p_user_id: query.from.id, p_source: query.data.slice(4),
  });
  if (error) return onDatabaseError();
  if (!data?.success) return new Response('OK');
  const edited = await call('editMessageText', {
    chat_id: query.from.id, message_id: query.message.message_id,
    parse_mode: 'HTML', text: ONBOARDING_WELCOME, reply_markup: ONBOARDING_SEARCH_KEYBOARD,
  });
  // Selection is persisted even if Telegram temporarily rejects the edit; /start retries the welcome.
  if (!edited || (edited.ok === false && !String(edited.description).includes('message is not modified'))) {
    await call('sendMessage', { chat_id: query.from.id, parse_mode: 'HTML',
      text: ONBOARDING_WELCOME, reply_markup: ONBOARDING_SEARCH_KEYBOARD });
  }
  return new Response('OK');
}