// Varian teks re-engagement berdasarkan gender. Hanya menggantikan teks dan tombol
// dua template juara; key template tetap sama agar statistik A/B tidak terpecah.
export type ReengagementGender = "cowok" | "cewek";

export interface GenderCopy {
  text: string;
  buttonText: string;
}

export const GENDER_COPY: Record<string, Record<ReengagementGender, GenderCopy[]>> = {
  cute_pleading_cat: {
    cowok: [
      { text: "Tadi ada cewek yang nanyain kamu lho... 🥺\n\nKatanya kangen ngobrol sama cowok yang asik. Mumpung lagi ramai yang standby, buruan sapa sebelum keduluan! 😉⚡", buttonText: "Temui Dia Sekarang 🥺" },
      { text: "Kemana aja sih bang? Kok tega ninggalin FizaTalk lama banget... 😤\n\nBanyak cewek baru yang lagi online dan butuh temen ngobrol seru.\n\nYuk masuk bentar, jangan biarin mereka nunggu!", buttonText: "Gak Cuek Kok, Gas! ⚡" },
    ],
    cewek: [
      { text: "Hari ini capek banget ya? Lagi overthinking? 🥺🤍\n\nKadang cerita ke orang asing itu jauh lebih bikin plong, tanpa takut dihakimi siapa-siapa.\n\nAda partner yang siap dengerin curhatan kamu sekarang...", buttonText: "Curhat Bebas Sekarang 🤍" },
      { text: "Ssstt... lagi bengong sendirian ya? 🤭\n\nDaripada scrolling medsos terus malah makin overthinking, mending ngobrol seru sama partner baru yang satu frekuensi.", buttonText: "Mulai Ngobrol Asik 💬" },
    ],
  },
  social_match_hearts: {
    cowok: [
      { text: "Ada yang baru aja nyari cowok persis kayak kamu nih 👀\n\nLagi pengin lawan ngobrol yang nyambung dan gak kaku. Daripada kepikiran, langsung samperin aja!", buttonText: "Cek Siapa Dia 👀" },
      { text: "Malam ini lagi ramai banget partner baru! ⚡🔥\n\nBanyak yang lagi standby nyari lawan ngobrol. Jangan sampai kelewatan, langsung sapa sekarang!", buttonText: "Cek Partner yang Cocok ⚡" },
    ],
    cewek: [
      { text: "Butuh teman ngobrol yang asik dan gak rese? ✨\n\nBanyak partner yang lagi online di FizaTalk nih. Obrolan santai tanpa beban, kalau gak cocok tinggal skip kapan aja!", buttonText: "Cari Teman Cerita ✨" },
      { text: "Jam segini biasanya obrolan paling nyambung... 🌙✨\n\nBanyak yang lagi online buat cerita random atau dengerin curhat.\n\nSekali klik langsung terhubung sama partner baru!", buttonText: "Mulai Obrolan Baru 💬" },
    ],
  },
};

export function normalizeReengagementGender(value: unknown): ReengagementGender | null {
  return value === "cowok" || value === "cewek" ? value : null;
}

/** Pilih varian gender secara bergiliran per pengguna; null bila tidak ada varian. */
export function pickGenderCopy(templateKey: string, gender: unknown, userId: number): GenderCopy | null {
  const g = normalizeReengagementGender(gender);
  const pool = g ? GENDER_COPY[templateKey]?.[g] : undefined;
  if (!pool?.length) return null;
  const day = Math.floor((Date.now() + 7 * 3_600_000) / 86_400_000); // hari WIB
  return pool[Math.abs(userId + day) % pool.length];
}
