// Percobaan pembayaran Sakurupiah:
// - QRIS: pilih urutan channel QRIS Sakurupiah dengan biaya termurah sesuai nominal paket,
//   lalu fallback otomatis ke channel QRIS berikutnya bila gagal.
// - DANA/GoPay: jika gagal, fallback ke urutan channel QRIS termurah pada transaksi yang sama.
// Pakasir dan QRIS manual tetap ditangani caller setelah seluruh channel QRIS tidak dapat dipakai.
export type SakurupiahQrisChannel = 'QRIS2' | 'QRISMU' | 'QRIS' | 'QRISC';
export type SakurupiahMethod = SakurupiahQrisChannel | 'DANA' | 'GOPAY' | 'SHOPEEPAY' | 'OVO';

export interface SakurupiahQrisChannelConfig {
  code: SakurupiahQrisChannel;
  percentRate: number; // misal 0.009 untuk 0.9%
  flatFee: number; // biaya tetap dalam Rupiah
  minAmount: number;
  maxAmount: number;
  enabled: boolean;
}

// Daftar tarif channel QRIS Sakurupiah sesuai endpoint list-payment.php.
// QRISC saat ini belum aktif di akun merchant sehingga enabled: false agar tidak menambah latensi.
export const SAKURUPIAH_QRIS_CHANNELS: readonly SakurupiahQrisChannelConfig[] = [
  { code: 'QRIS2', percentRate: 0.009, flatFee: 0, minAmount: 100, maxAmount: 10_000_000, enabled: true },
  { code: 'QRISMU', percentRate: 0.008, flatFee: 250, minAmount: 500, maxAmount: 5_000_000, enabled: true },
  { code: 'QRIS', percentRate: 0.007, flatFee: 350, minAmount: 500, maxAmount: 2_000_000, enabled: true },
  { code: 'QRISC', percentRate: 0.007, flatFee: 100, minAmount: 200, maxAmount: 20_000_000, enabled: false },
];

export function isSakurupiahQrisMethod(method: SakurupiahMethod): method is SakurupiahQrisChannel {
  return method === 'QRIS' || method === 'QRIS2' || method === 'QRISMU' || method === 'QRISC';
}

export function calculateSakurupiahQrisFee(amount: number, channel: SakurupiahQrisChannelConfig): number {
  return Math.round(amount * channel.percentRate) + channel.flatFee;
}

// Urutkan channel QRIS aktif dari biaya (fee) termurah untuk nominal paket tertentu.
export function getCheapestQrisChannels(
  amount: number,
  channels: readonly SakurupiahQrisChannelConfig[] = SAKURUPIAH_QRIS_CHANNELS,
): SakurupiahQrisChannel[] {
  const eligible = channels.filter(
    (ch) => ch.enabled && amount >= ch.minAmount && amount <= ch.maxAmount,
  );
  const pool = eligible.length > 0 ? eligible : channels.filter((ch) => ch.enabled);
  return [...pool]
    .sort((a, b) => calculateSakurupiahQrisFee(amount, a) - calculateSakurupiahQrisFee(amount, b))
    .map((ch) => ch.code);
}

export interface SakurupiahInvoiceParamsLike {
  method: SakurupiahMethod;
  amount: number;
  merchantRef: string;
  productName: string;
  customerName?: string;
  expired?: number;
}

export interface SakurupiahInvoiceLike {
  success: boolean;
  trxId?: string;
  qrString?: string;
  checkoutUrl?: string;
  paymentNo?: string;
  error?: string;
}

function nonEmpty(value: unknown): value is string {
  return typeof value === 'string' && value.trim().length > 0;
}

export function isSakurupiahInvoiceUsable(method: SakurupiahMethod, invoice: SakurupiahInvoiceLike): boolean {
  if (!invoice.success || !nonEmpty(invoice.trxId)) return false;
  if (isSakurupiahQrisMethod(method)) return nonEmpty(invoice.qrString);
  return nonEmpty(invoice.paymentNo) || nonEmpty(invoice.checkoutUrl);
}

export async function createSakurupiahWithQrisFallback<T extends SakurupiahInvoiceLike>(
  params: SakurupiahInvoiceParamsLike,
  createInvoice: (params: SakurupiahInvoiceParamsLike) => Promise<T>,
  channels: readonly SakurupiahQrisChannelConfig[] = SAKURUPIAH_QRIS_CHANNELS,
): Promise<{
  invoice: T;
  method: SakurupiahMethod;
  requestedMethod: SakurupiahMethod;
  channel: SakurupiahMethod;
  attemptedChannels: SakurupiahMethod[];
}> {
  const requestedMethod = params.method;
  const attemptedChannels: SakurupiahMethod[] = [];

  if (!isSakurupiahQrisMethod(requestedMethod)) {
    attemptedChannels.push(requestedMethod);
    const primary = await createInvoice(params);
    if (isSakurupiahInvoiceUsable(requestedMethod, primary)) {
      return { invoice: primary, method: requestedMethod, requestedMethod, channel: requestedMethod, attemptedChannels };
    }
    if (requestedMethod !== 'DANA' && requestedMethod !== 'GOPAY') {
      return { invoice: primary, method: requestedMethod, requestedMethod, channel: requestedMethod, attemptedChannels };
    }
    console.log(`[SAKURUPIAH] ${requestedMethod} unavailable, retrying via cheapest QRIS waterfall`);
  }

  const qrisOrder = getCheapestQrisChannels(params.amount, channels);
  let lastInvoice: T | undefined;
  let lastChannel: SakurupiahMethod = qrisOrder[0] ?? 'QRIS';

  for (const channel of qrisOrder) {
    attemptedChannels.push(channel);
    const invoice = await createInvoice({ ...params, method: channel });
    lastInvoice = invoice;
    lastChannel = channel;
    if (isSakurupiahInvoiceUsable(channel, invoice)) {
      if (attemptedChannels.length > 1) {
        console.log(`[SAKURUPIAH] Fallback succeeded on ${channel} (attempts: ${attemptedChannels.join(' -> ')})`);
      }
      // Normalisasi method menjadi 'QRIS' agar penyimpanan DB & UI QRIS tetap konsisten.
      return { invoice, method: 'QRIS', requestedMethod, channel, attemptedChannels };
    }
    console.log(`[SAKURUPIAH] ${channel} unavailable (${invoice.error || 'unusable'}), trying next QRIS channel`);
  }

  return {
    invoice: (lastInvoice ?? { success: false, error: 'No active QRIS channel' }) as T,
    method: 'QRIS',
    requestedMethod,
    channel: lastChannel,
    attemptedChannels,
  };
}
