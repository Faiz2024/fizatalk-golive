export interface ReengagementTemplate {
  key: string;
  text: string;
  buttonText: string;
  fileId: string;
  imageUrl?: string;
}

export interface ReengagementMetric {
  key: string;
  sent: number;
  clicks: number;
  uniqueClicks: number;
  ctr: number;
}

export interface GeneratedReengagementChallenger {
  text: string;
  buttonText: string;
  imagePrompt: string;
}

export const DEFAULT_REENGAGEMENT_TEMPLATES: ReengagementTemplate[] = [
  {
    key: "cute_pleading_cat",
    imageUrl: "https://images.unsplash.com/photo-1514888286974-6c03e2ca1dba?w=800",
    text: "Sayang!!! 🥺\n\nKangen deh, udah lama kita gak chatan bareng... Kamu kemana aja sih? 🥺👉👈\n\nYuk cari teman ngobrol atau partner seru baru sekarang! Banyak yang nyariin kamu lho...",
    buttonText: "Temui Dia Kembali 🥺",
    fileId: "",
  },
  {
    key: "mysterious_gift_box",
    imageUrl: "https://images.unsplash.com/photo-1549465220-1a8b9238cd48?w=800",
    text: "Ada yang mau ngirimin hadiah spesial ke kamu! 🎁✨\n\nPenasaran siapa dan apa hadiahnya? Jangan sampai terlewat lho, langsung cari tahu partner kamu sekarang juga!",
    buttonText: "Cari Hadiahnya 🎁",
    fileId: "",
  },
  {
    key: "grumpy_cute_cat",
    imageUrl: "https://images.unsplash.com/photo-1513360309081-36f5e878fc9e?w=800",
    text: "Kamu darimana aja sih? 😤\n\nKok tega ninggalin aku sendirian di sini... Cepat kembali dan jawab aku sekarang! Aku udah siapin partner yang cocok banget buat kamu.",
    buttonText: "Jawab Sekarang 😤",
    fileId: "",
  },
  {
    key: "social_match_hearts",
    imageUrl: "https://images.unsplash.com/photo-1518199266791-5375a83190b7?w=800",
    text: "Banyak partner baru yang lagi nungguin kamu nih! ⚡🔥\n\nAda yang cocok banget sama kriteria kamu. Yuk, mulai cari partner baru dan langsung ngobrol seru!",
    buttonText: "Mulai Cari Partner ⚡",
    fileId: "",
  },
];

const KEY_PATTERN = /^[a-z0-9_]{3,48}$/;

function normalizeTemplate(value: unknown): ReengagementTemplate | null {
  if (!value || typeof value !== "object") return null;
  const item = value as Record<string, unknown>;
  const key = typeof item.key === "string" ? item.key : "";
  const text = typeof item.text === "string" ? item.text.trim() : "";
  const buttonText = typeof item.buttonText === "string" ? item.buttonText.trim() : "";
  const fileId = typeof item.fileId === "string" ? item.fileId : "";
  const imageUrl = typeof item.imageUrl === "string" && /^https:\/\//i.test(item.imageUrl) ? item.imageUrl : undefined;
  if (!KEY_PATTERN.test(key) || text.length < 10 || text.length > 700 || buttonText.length < 2 || buttonText.length > 40) return null;
  if (!fileId && !imageUrl) return null;
  return { key, text, buttonText, fileId, ...(imageUrl ? { imageUrl } : {}) };
}

export function loadReengagementTemplates(settings: Record<string, string>): ReengagementTemplate[] {
  let parsed: unknown;
  try {
    parsed = settings.reengage_active_templates ? JSON.parse(settings.reengage_active_templates) : undefined;
  } catch {
    parsed = undefined;
  }
  const source = Array.isArray(parsed) && parsed.length === 4 ? parsed : DEFAULT_REENGAGEMENT_TEMPLATES;
  const templates = source.map(normalizeTemplate);
  if (templates.some((template) => !template) || new Set(templates.map((template) => template?.key)).size !== 4) {
    return DEFAULT_REENGAGEMENT_TEMPLATES.map((template) => ({
      ...template,
      fileId: settings[`reengage_file_id_${template.key}`] || template.fileId,
      imageUrl: settings[`reengage_url_${template.key}`] || template.imageUrl,
    }));
  }
  return (templates as ReengagementTemplate[]).map((template) => ({
    ...template,
    fileId: settings[`reengage_file_id_${template.key}`] || template.fileId,
    imageUrl: settings[`reengage_url_${template.key}`] || template.imageUrl,
  }));
}

export function rankWeeklyTemplates(
  templates: ReengagementTemplate[],
  metrics: ReengagementMetric[],
): { champions: ReengagementTemplate[]; losers: ReengagementTemplate[]; ranked: ReengagementMetric[] } {
  const byKey = new Map(metrics.map((metric) => [metric.key, metric]));
  const ranked = templates.map((template, index) => ({
    ...(byKey.get(template.key) ?? { key: template.key, sent: 0, clicks: 0, uniqueClicks: 0, ctr: 0 }),
    index,
  })).sort((a, b) => b.ctr - a.ctr || b.uniqueClicks - a.uniqueClicks || b.sent - a.sent || a.index - b.index);
  const championKeys = new Set(ranked.slice(0, 2).map((metric) => metric.key));
  return {
    champions: templates.filter((template) => championKeys.has(template.key)),
    losers: templates.filter((template) => !championKeys.has(template.key)),
    ranked: ranked.map(({ index: _index, ...metric }) => metric),
  };
}

export function escapeTelegramHtml(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

export function personalizeReengagementText(text: string, firstName: string): string {
  const safeName = String(firstName ?? "").trim().slice(0, 60);
  const personalized = text.includes("{first_name}")
    ? text.replaceAll("{first_name}", safeName || "Teman")
    : text.replace("Sayang!!!", safeName ? `${safeName} sayang!!!` : "Sayang!!!");
  return escapeTelegramHtml(personalized);
}

export function normalizeGeneratedChallengers(value: unknown, cycleId: string): GeneratedReengagementChallenger[] {
  const items = (value as { challengers?: unknown })?.challengers;
  if (!Array.isArray(items) || items.length !== 2) throw new Error("AI harus menghasilkan tepat dua penantang.");
  return items.map((raw, index) => {
    const item = raw as Record<string, unknown>;
    let text = typeof item.text === "string" ? item.text.trim() : "";
    const buttonText = typeof item.button_text === "string" ? item.button_text.trim() : "";
    const imagePrompt = typeof item.image_prompt === "string" ? item.image_prompt.trim() : "";
    if (text.length < 30 || text.length > 650 || buttonText.length < 4 || buttonText.length > 40 || imagePrompt.length < 20 || imagePrompt.length > 1200) {
      throw new Error(`Penantang ${index + 1} tidak memenuhi batas panjang.`);
    }
    if (/https?:\/\//i.test(`${text}\n${buttonText}`)) throw new Error("Draf tidak boleh memuat tautan.");
    if (!text.includes("{first_name}")) text = `{first_name}, ${text}`;
    return { text, buttonText, imagePrompt };
  });
}

export function reengagementReviewKeyboard(cycleId: string) {
  return {
    inline_keyboard: [[
      { text: "✅ Setujui & Aktifkan", callback_data: `ra_approve_${cycleId}` },
      { text: "❌ Tolak", callback_data: `ra_reject_${cycleId}` },
    ]],
  };
}

export function buildReengagementReviewText(input: {
  weekStart: string;
  analysisStart: string;
  analysisEnd: string;
  ranked: ReengagementMetric[];
  challengers: ReengagementTemplate[];
}): string {
  const lines = input.ranked.map((metric, index) =>
    `${index + 1}. ${metric.key} — ${metric.sent} kirim, ${metric.uniqueClicks} pengguna kembali, CTR ${metric.ctr.toFixed(2)}%${index < 2 ? " ✅ DIPERTAHANKAN" : " ♻️ DIGANTI"}`
  );
  const drafts = input.challengers.map((draft, index) =>
    `PENANTANG ${index + 1} (${draft.key})\nTombol: ${draft.buttonText}\n${draft.text}`
  );
  const noDeliveryData = input.ranked.every((metric) => metric.sent === 0)
    ? "\nCatatan: pencatatan kirim per template baru dimulai; peringkat awal memakai interaksi yang tersedia.\n"
    : "";
  return `🤖 TINJAUAN RE-ENGAGEMENT MINGGUAN\nPeriode: ${input.analysisStart} s.d. ${input.analysisEnd} WIB${noDeliveryData}\n${lines.join("\n")}\n\n${drafts.join("\n\n")}\n\nBelum ada perubahan pada template aktif. Persetujuan akan mempertahankan dua juara dan mengaktifkan dua penantang.`;
}
