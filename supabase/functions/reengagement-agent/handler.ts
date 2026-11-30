import { corsHeaders } from "npm:@supabase/supabase-js@2/cors";
import { z } from "npm:zod@3.25.76";
import { getServiceClient } from "../_shared/service-client.ts";
import { validWebhookSecret } from "../_shared/telegram-webhook-auth.ts";
import {
  buildReengagementReviewText,
  rankWeeklyTemplates,
  reengagementReviewKeyboard,
  type ReengagementMetric,
  type ReengagementTemplate,
} from "../_shared/reengagement-agent-policy.ts";
import {
  generateReengagementChallengers,
  generateReengagementImage,
  reengagementGatewayError,
} from "./generator.ts";

const RequestSchema = z.object({
  action: z.enum(["scheduled", "manual"]),
  force: z.boolean().optional().default(false),
});
const PROJECT_PUBLISHABLE_KEY = "sb_publishable_Z4zdRLwzbv2EbDzQYwGh-A_Ln0afzTF";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

async function telegram(botToken: string, method: string, body: unknown): Promise<any> {
  const response = await fetch(`https://api.telegram.org/bot${botToken}/${method}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(15_000),
  });
  const result = await response.json().catch(() => null);
  if (!response.ok || !result?.ok) throw new Error(`Telegram ${method} gagal: ${result?.description ?? response.status}`);
  return result.result;
}

async function uploadDraftPhoto(
  botToken: string,
  adminId: string,
  index: number,
  image: Blob,
  text: string,
): Promise<{ fileId: string; messageId: number }> {
  const form = new FormData();
  form.set("chat_id", adminId);
  form.set("photo", image, `reengagement-draft-${index + 1}.jpg`);
  form.set("caption", `🧪 PRATINJAU PENANTANG ${index + 1}\n\n${text}`);
  const response = await fetch(`https://api.telegram.org/bot${botToken}/sendPhoto`, {
    method: "POST",
    body: form,
    signal: AbortSignal.timeout(45_000),
  });
  const result = await response.json().catch(() => null);
  if (!response.ok || !result?.ok) throw new Error(`Unggah gambar ke Telegram gagal: ${result?.description ?? response.status}`);
  const photos = result.result?.photo;
  const fileId = Array.isArray(photos) ? photos[photos.length - 1]?.file_id : undefined;
  if (!fileId || !result.result?.message_id) throw new Error("Telegram tidak mengembalikan file_id gambar.");
  return { fileId, messageId: result.result.message_id };
}

async function notifyAdmin(botToken: string, adminId: string, text: string): Promise<void> {
  try {
    await telegram(botToken, "sendMessage", { chat_id: Number(adminId), text });
  } catch (error) {
    console.error("[REENGAGEMENT_AGENT] Notifikasi admin gagal:", error instanceof Error ? error.message : "unknown");
  }
}

async function runAgent(supabase: any, botToken: string, adminId: string, force: boolean): Promise<Response> {
  const { data: claim, error: claimError } = await supabase.rpc("claim_reengagement_agent_weekly", {
    p_force: force,
    p_lease_seconds: 900,
  });
  if (claimError) throw claimError;
  if (!claim?.claimed) return json({ ok: true, skipped: claim?.reason ?? "not_claimed", status: claim?.status });

  const cycleId = claim.cycle_id as string;
  const leaseToken = claim.lease_token as string;
  try {
    const templates = claim.templates as ReengagementTemplate[];
    const performance = claim.performance as ReengagementMetric[];
    const { champions, ranked } = rankWeeklyTemplates(templates, performance);
    const generated = await generateReengagementChallengers({ cycleId, champions, performance: ranked });
    const challengers: ReengagementTemplate[] = [];
    const previewMessageIds: number[] = [];

    // Tepat dua gambar per siklus, dibuat berurutan agar biaya dan konkurensi tetap terkendali.
    for (let index = 0; index < 2; index++) {
      const image = await generateReengagementImage(generated[index].imagePrompt);
      const uploaded = await uploadDraftPhoto(botToken, adminId, index, image, generated[index].text);
      previewMessageIds.push(uploaded.messageId);
      challengers.push({
        key: `ai_${String(claim.week_start).replaceAll("-", "").slice(2)}_${index + 1}`,
        text: generated[index].text,
        buttonText: generated[index].buttonText,
        fileId: uploaded.fileId,
      });
    }

    const { data: completed, error: completeError } = await supabase.rpc("complete_reengagement_agent_generation", {
      p_cycle_id: cycleId,
      p_lease_token: leaseToken,
      p_champions: champions,
      p_challengers: challengers,
    });
    if (completeError) throw completeError;
    if (!completed?.success) throw new Error(`Draf tidak dapat diselesaikan: ${completed?.error ?? "unknown"}`);

    const review = await telegram(botToken, "sendMessage", {
      chat_id: Number(adminId),
      text: buildReengagementReviewText({
        weekStart: claim.week_start,
        analysisStart: claim.analysis_start,
        analysisEnd: claim.analysis_end,
        ranked,
        challengers,
      }),
      reply_markup: reengagementReviewKeyboard(cycleId),
    });
    const { data: messageSaved, error: messageError } = await supabase.rpc("set_reengagement_agent_admin_message", {
      p_cycle_id: cycleId,
      p_message_id: review.message_id,
      p_preview_message_ids: previewMessageIds,
    });
    if (messageError) throw messageError;
    if (!messageSaved) throw new Error("Pesan tinjauan tidak dapat dikaitkan ke siklus.");
    await telegram(botToken, "pinChatMessage", {
      chat_id: Number(adminId),
      message_id: review.message_id,
      disable_notification: false,
    });

    return json({ ok: true, outcome: "pending_approval", cycle_id: cycleId, admin_message_id: review.message_id });
  } catch (error) {
    const failure = reengagementGatewayError(error);
    console.error(`[REENGAGEMENT_AGENT] ${failure.kind}: ${failure.message}`);
    const pauseKind = ["credits", "permission", "refusal"].includes(failure.kind) ? failure.kind : null;
    await supabase.rpc("fail_reengagement_agent_cycle", {
      p_cycle_id: cycleId,
      p_lease_token: leaseToken,
      p_error: failure.message,
      p_pause_kind: pauseKind,
      p_resume_at: null,
    });
    const adminMessage = failure.kind === "credits"
      ? "⏸️ Agen re-engagement dijeda karena kredit/konfigurasi AI perlu dipulihkan. Template lama tetap aktif."
      : failure.kind === "permission"
        ? "⏸️ Agen re-engagement dijeda karena izin AI ditolak. Template lama tetap aktif."
        : failure.kind === "refusal"
          ? "⏸️ AI menolak membuat draf re-engagement. Template lama tetap aktif; pembuatan baru memerlukan tindakan admin."
          : failure.kind === "rate_limit"
            ? "⚠️ Batas AI tercapai. Tidak ada percobaan ulang langsung; template lama tetap aktif dan siklus berikutnya tetap terjadwal."
            : "⚠️ Pembuatan draf re-engagement gagal. Template lama tetap aktif; admin dapat mencoba lagi dengan /reengage_run.";
    await notifyAdmin(botToken, adminId, adminMessage);
    return json({ ok: false, outcome: "failed", kind: failure.kind });
  }
}

export async function handleReengagementAgent(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const serviceAuthorized = validWebhookSecret(req.headers.get("authorization"), `Bearer ${serviceKey}`);
  const scheduledAuthorized = validWebhookSecret(req.headers.get("apikey"), PROJECT_PUBLISHABLE_KEY);
  if (!serviceAuthorized && !scheduledAuthorized) return json({ error: "Unauthorized" }, 401);

  let parsed: z.infer<typeof RequestSchema>;
  try {
    parsed = RequestSchema.parse(await req.json());
  } catch {
    return json({ error: "Payload tidak valid" }, 400);
  }
  if (!serviceAuthorized && (parsed.action !== "scheduled" || parsed.force)) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const botToken = Deno.env.get("TELEGRAM_BOT_TOKEN") ?? "";
  const adminId = Deno.env.get("TELEGRAM_CS_CHAT_ID") ?? "";
  if (!supabaseUrl || !serviceKey || !botToken || !adminId) {
    return json({ error: "Konfigurasi agen re-engagement belum lengkap" }, 500);
  }
  const supabase = getServiceClient(supabaseUrl, serviceKey);
  try {
    return await runAgent(supabase, botToken, adminId, serviceAuthorized && parsed.action === "manual" && parsed.force);
  } catch (error) {
    console.error("[REENGAGEMENT_AGENT] Request failure:", error instanceof Error ? error.message : "unknown");
    return json({ error: "Agen re-engagement gagal memproses pekerjaan" }, 500);
  }
}
