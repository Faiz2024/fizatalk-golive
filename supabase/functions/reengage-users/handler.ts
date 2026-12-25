import { getServiceClient } from "../_shared/service-client.ts";
import { corsHeaders } from "npm:@supabase/supabase-js@2/cors";
import {
  pickBalancedReengagementTemplate,
  reengagementWindow,
  runReengagementDrip,
} from "../_shared/reengagement-policy.ts";
import { loadReengagementTemplates, personalizeReengagementText } from "../_shared/reengagement-agent-policy.ts";
import { pickGenderCopy } from "../_shared/reengagement-gender-copy.ts";

let running = false;
let cooldownUntil = 0;

interface TelegramPhoto {
  file_id: string;
  file_unique_id: string;
  file_size?: number;
  width: number;
  height: number;
}

interface TelegramSendPhotoResponse {
  ok: boolean;
  result?: {
    message_id: number;
    photo?: TelegramPhoto[];
  };
  description?: string;
  error_code?: number;
  parameters?: { retry_after?: number };
}

export async function handleReengageUsers(req: Request): Promise<Response> {
  const deadline = Date.now() + 75_000;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const botToken = Deno.env.get("TELEGRAM_BOT_TOKEN");

  if (!botToken || !supabaseUrl || !supabaseKey) {
    return new Response(JSON.stringify({ error: "Bot configuration is missing" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  // Pengamanan: Hanya izinkan jika x-cron-secret atau Authorization header valid
  const authHeader = req.headers.get("Authorization");
  const cronSecretHeader = req.headers.get("x-cron-secret");
  const expectedCronSecret = "fizatalk_reengage_cron_secret_2026_xyz";

  const isAuthorized = 
    (cronSecretHeader === expectedCronSecret) || 
    authHeader === `Bearer ${supabaseKey}`;

  if (!isAuthorized) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  if (running || Date.now() < cooldownUntil || !reengagementWindow()) {
    return new Response(JSON.stringify({ success: true, skipped: "busy_or_quiet_hours" }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  running = true;

  try {
    const supabase = getServiceClient(supabaseUrl, supabaseKey);
    // 1. Ambil cached file_ids dan base asset URL dari bot_settings (hanya key reengage_*)
    const { data: settingsData, error: settingsError } = await supabase
      .from("bot_settings")
      .select("key, value")
      .like("key", "reengage_%");
    if (settingsError) throw settingsError;

    const settings = (settingsData ?? []).reduce((acc, curr) => {
      acc[curr.key] = curr.value;
      return acc;
    }, {} as Record<string, string>);

    // 2. Empat template aktif dibaca sekali per batch; fallback lama tetap tersedia.
    const templates = loadReengagementTemplates(settings);
    const cachedFileIds: Record<string, string> = Object.fromEntries(
      templates.map((template) => [template.key, template.fileId]),
    );

    // One bounded atomic claim; no chaining or parallel blast.
    const { data, error } = await supabase.rpc("claim_reengagement_drip", { p_limit: null });
    if (error) throw error;
    const users: any[] = data ?? [];

    if (users.length === 0) {
      return new Response(JSON.stringify({ message: "No inactive users found for re-engagement" }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // Satu lookup PK untuk gender seluruh batch (maks 40 baris).
    const genders = new Map<number, string | null>();
    const { data: genderRows } = await supabase.from("telegram_users").select("id, gender").in("id", users.map((u) => u.id));
    for (const row of genderRows ?? []) genders.set(Number(row.id), row.gender);

    let successCount = 0, blockedCount = 0, errorCount = 0;
    const templateCounts = new Map<string, number>();
    const results: { id: number; status: string; message_id: number | null; prev: string | null; claimed_at: string; last_active: string; template_key: string | null; retry_after?: number }[] = [];
    const resultFor = (user: any, status: string, messageId: number | null, templateKey: string | null = null) => ({
      id: user.id, status, message_id: messageId, prev: user.prev_sent_at,
      claimed_at: user.claimed_at, last_active: user.last_active, template_key: templateKey,
    });
    const flushResults = async () => {
      if (results.length === 0) return;
      const { error: finErr } = await supabase.rpc("finish_reengagement_batch", { p_results: [...results] });
      if (finErr) throw finErr;
      results.length = 0;
    };

    const processUser = async (user: any): Promise<boolean> => {
      const template = pickBalancedReengagementTemplate(
        templates,
        templateCounts,
        user.last_reengagement_template,
      );
      const photoSource = cachedFileIds[template.key] || template.imageUrl;
      const genderCopy = pickGenderCopy(template.key, genders.get(Number(user.id)), Number(user.id));
      const personalizedText = personalizeReengagementText(genderCopy?.text ?? template.text, user.first_name);
      const buttonText = genderCopy?.buttonText ?? template.buttonText;

      try {
        const sendResp = await fetch(`https://api.telegram.org/bot${botToken}/sendPhoto`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          signal: AbortSignal.timeout(10_000),
          body: JSON.stringify({
            chat_id: user.id,
            photo: photoSource,
            caption: personalizedText,
            parse_mode: "HTML",
            reply_markup: { inline_keyboard: [[{ text: buttonText, callback_data: `reengage:${template.key}` }]] },
          }),
        });
        const sendResult = (await sendResp.json()) as TelegramSendPhotoResponse;

        if (sendResult.ok && sendResult.result) {
          successCount++;
          templateCounts.set(template.key, (templateCounts.get(template.key) ?? 0) + 1);
          if (!cachedFileIds[template.key] && sendResult.result.photo?.length) {
            const fileId = sendResult.result.photo[sendResult.result.photo.length - 1]?.file_id;
            if (fileId) {
              cachedFileIds[template.key] = fileId;
              supabase.from("bot_settings").upsert({
                key: `reengage_file_id_${template.key}`, value: fileId, updated_at: new Date().toISOString(),
              }).then(() => {}, () => {});
            }
          }
          results.push(resultFor(user, "sent", sendResult.result.message_id, template.key));
          if (user.last_reengagement_message_id) {
            await fetch(`https://api.telegram.org/bot${botToken}/deleteMessage`, {
              method: "POST", headers: { "Content-Type": "application/json" },
              signal: AbortSignal.timeout(3000),
              body: JSON.stringify({ chat_id: user.id, message_id: Number(user.last_reengagement_message_id) }),
            }).then(r => r.body?.cancel()).catch(() => {});
          }
        } else {
          const desc = sendResult.description || "";
          if (sendResult.error_code === 403 || desc.includes("blocked") || desc.includes("deactivated") || desc.includes("chat not found")) {
            blockedCount++;
            results.push(resultFor(user, "blocked", null));
          } else {
            errorCount++;
            // 400 = error permanen (data/format) → lewati 30 hari; lainnya dicoba lagi
            const st = sendResult.error_code === 400 ? "permanent" : "error";
            results.push({ ...resultFor(user, st, null), retry_after: sendResult.parameters?.retry_after });
            if (sendResult.error_code === 429 || (sendResult.error_code ?? 0) >= 500) {
              cooldownUntil = Date.now() + Math.max(60, sendResult.parameters?.retry_after ?? 60) * 1000;
              return false;
            }
          }
        }
      } catch (err) {
        errorCount++;
        results.push(resultFor(user, "error", null));
        cooldownUntil = Date.now() + 60_000;
        return false;
      }
      return true;
    };

    const processed = await runReengagementDrip(users, async (user) => {
      const keepGoing = await processUser(user);
      // Persist progress in small chunks so a terminated invocation cannot lose a full batch.
      if (results.length >= 10) await flushResults();
      return keepGoing;
    }, undefined, Date.now, deadline);
    for (const user of users.slice(processed)) {
      results.push(resultFor(user, "unattempted", null));
    }

    // 4. Simpan hasil + statistik harian WIB dalam 1 RPC
    await flushResults();

    console.log(`[Reengage] Batch completed. Sent: ${successCount}, Blocked: ${blockedCount}, Error: ${errorCount}`);

    return new Response(JSON.stringify({
      success: true, processed, sent: successCount, blocked: blockedCount, errors: errorCount, deferred: users.length - processed,
    }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  } catch (e) {
    const msg = (e as Error).message;
    cooldownUntil = Date.now() + 60_000;
    console.warn("[reengage-users] Batch paused: database or delivery unavailable");

    return new Response(JSON.stringify({ error: msg }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } finally {
    running = false;
  }
}
