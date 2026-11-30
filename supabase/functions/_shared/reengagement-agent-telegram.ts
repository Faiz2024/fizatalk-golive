interface ReengagementCallbackQuery {
  id: string;
  from: { id: number };
  data?: string;
  message?: { message_id: number; chat: { id: number }; text?: string };
}

interface ReengagementMessage {
  from: { id: number };
  chat: { id: number };
  text?: string;
}

interface ReengagementTelegramContext {
  db: any;
  botToken: string;
  adminChatId?: string;
  onDatabaseError: () => Response;
}

function responseOk(): Response {
  return new Response("OK", { status: 200 });
}

async function call(botToken: string, method: string, body: unknown): Promise<any> {
  const response = await fetch(`https://api.telegram.org/bot${botToken}/${method}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(10_000),
  });
  const result = await response.json().catch(() => null);
  return { httpOk: response.ok, ...result };
}

function authorizedAdmin(fromId: number, chatId: number, adminChatId?: string): boolean {
  return Boolean(adminChatId && String(fromId) === adminChatId && String(chatId) === adminChatId);
}

function dispatchManualRun(): void {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return;
  const task = fetch(`${url}/functions/v1/reengagement-agent`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify({ action: "manual", force: true }),
  }).then(async (response) => {
    await response.body?.cancel();
    if (!response.ok) console.error(`[REENGAGEMENT_AGENT] Dispatch gagal: ${response.status}`);
  }).catch((error) => console.error("[REENGAGEMENT_AGENT] Dispatch error:", error instanceof Error ? error.message : "unknown"));
  try { (globalThis as any).EdgeRuntime?.waitUntil?.(task); } catch { /* Railway menjaga promise tetap berjalan */ }
}

export async function handleReengagementAgentCallback(
  query: ReengagementCallbackQuery,
  context: ReengagementTelegramContext,
): Promise<Response | null> {
  const match = (query.data ?? "").match(/^ra_(approve|reject)_([0-9a-f-]{36})$/i);
  if (!match) return null;
  const [, action, cycleId] = match;
  if (!query.message || !authorizedAdmin(query.from.id, query.message.chat.id, context.adminChatId)) {
    await call(context.botToken, "answerCallbackQuery", { callback_query_id: query.id, text: "⛔ Hanya admin.", show_alert: true });
    return responseOk();
  }

  await call(context.botToken, "answerCallbackQuery", { callback_query_id: query.id, text: "⏳ Memproses keputusan..." });
  const { data: result, error } = await context.db.rpc("resolve_reengagement_agent_cycle", {
    p_cycle_id: cycleId,
    p_admin_id: query.from.id,
    p_action: action,
  });
  if (error) return context.onDatabaseError();

  const original = query.message.text ?? "Tinjauan re-engagement";
  const errorMessages: Record<string, string> = {
    active_templates_changed: "Template aktif berubah sejak draf dibuat. Buat draf baru agar perubahan lain tidak tertimpa.",
    already_resolved: "Draf ini sudah diproses.",
  };
  const suffix = result?.success
    ? action === "approve"
      ? "✅ DISETUJUI. Dua juara dan dua penantang kini aktif untuk pengiriman berikutnya."
      : "❌ DITOLAK. Semua template lama tetap aktif."
    : `⚠️ ${errorMessages[result?.error] ?? "Draf tidak dapat diproses."}`;
  await call(context.botToken, "editMessageText", {
    chat_id: query.message.chat.id,
    message_id: query.message.message_id,
    text: `${original}\n\n${suffix}`,
  });
  if (result?.success) {
    await call(context.botToken, "unpinChatMessage", { chat_id: query.message.chat.id, message_id: query.message.message_id });
  }
  return responseOk();
}

export async function handleReengagementAgentMessage(
  message: ReengagementMessage,
  context: ReengagementTelegramContext,
): Promise<Response | null> {
  const text = message.text?.trim() ?? "";
  if (!/^\/reengage_(run|resume)(?:@\S+)?$/i.test(text)) return null;
  if (!authorizedAdmin(message.from.id, message.chat.id, context.adminChatId)) {
    await call(context.botToken, "sendMessage", { chat_id: message.chat.id, text: "⛔ Perintah ini hanya untuk admin." });
    return responseOk();
  }

  if (text.toLowerCase().startsWith("/reengage_resume")) {
    const { error } = await context.db.rpc("resume_reengagement_agent");
    if (error) return context.onDatabaseError();
    await call(context.botToken, "sendMessage", { chat_id: message.chat.id, text: "✅ Agen re-engagement aktif kembali. Persetujuan admin tetap wajib." });
    return responseOk();
  }

  dispatchManualRun();
  await call(context.botToken, "sendMessage", {
    chat_id: message.chat.id,
    text: "⏳ Evaluasi dan pembuatan draf dimulai. Jika siklus minggu ini belum selesai, bot tidak akan menggandakannya.",
  });
  return responseOk();
}
