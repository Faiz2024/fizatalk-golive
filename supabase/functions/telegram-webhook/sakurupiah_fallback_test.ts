import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  createSakurupiahWithQrisFallback,
  getCheapestQrisChannels,
  isSakurupiahInvoiceUsable,
  isSakurupiahQrisMethod,
  type SakurupiahInvoiceLike,
  type SakurupiahInvoiceParamsLike,
  type SakurupiahMethod,
} from '../_shared/sakurupiah-fallback.ts';

const params: SakurupiahInvoiceParamsLike = {
  method: 'DANA', amount: 7000, merchantRef: 'p_test', productName: 'PREMIUM 1 HARI',
};

function invoice(method: SakurupiahMethod, overrides: Partial<SakurupiahInvoiceLike> = {}): SakurupiahInvoiceLike {
  return {
    success: true,
    trxId: `trx_${method}`,
    qrString: isSakurupiahQrisMethod(method) ? `https://sakurupiah.id/qr/${method}.png` : undefined,
    paymentNo: method === 'DANA' ? 'https://link.dana.id/pay' : undefined,
    checkoutUrl: method === 'GOPAY' ? 'https://checkout.example/gopay' : undefined,
    ...overrides,
  };
}

Deno.test('orders QRIS channels by lowest fee for package amounts below Rp175.000', () => {
  assertEquals(getCheapestQrisChannels(2000), ['QRIS2', 'QRISMU', 'QRIS']);
  assertEquals(getCheapestQrisChannels(7000), ['QRIS2', 'QRISMU', 'QRIS']);
  assertEquals(getCheapestQrisChannels(28000), ['QRIS2', 'QRISMU', 'QRIS']);
  assertEquals(getCheapestQrisChannels(99000), ['QRIS2', 'QRISMU', 'QRIS']);
});

Deno.test('orders QRIS channels by lowest fee for amounts Rp175.000 and above', () => {
  assertEquals(getCheapestQrisChannels(200000), ['QRIS', 'QRIS2', 'QRISMU']);
});

Deno.test('QRIS tries cheapest channel first and falls back to QRISMU then QRIS on failure', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback({ ...params, method: 'QRIS', amount: 7000 }, async (request) => {
    attempts.push(request.method);
    if (request.method === 'QRIS2') return { success: false, error: 'Gagal membuat Invoice' };
    return invoice(request.method);
  });
  assertEquals(attempts, ['QRIS2', 'QRISMU']);
  assertEquals(result.method, 'QRIS');
  assertEquals(result.channel, 'QRISMU');
  assertEquals(isSakurupiahInvoiceUsable(result.method, result.invoice), true);
});

Deno.test('QRIS falls back all the way to third channel when first two fail', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback({ ...params, method: 'QRIS', amount: 28000 }, async (request) => {
    attempts.push(request.method);
    if (request.method === 'QRIS2' || request.method === 'QRISMU') {
      return { success: false, error: 'Channel unavailable' };
    }
    return invoice(request.method);
  });
  assertEquals(attempts, ['QRIS2', 'QRISMU', 'QRIS']);
  assertEquals(result.method, 'QRIS');
  assertEquals(result.channel, 'QRIS');
});

Deno.test('failed DANA payment retries as Sakurupiah QRIS on the same transaction', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback(params, async (request) => {
    attempts.push(request.method);
    return request.method === 'DANA' ? { success: false, error: 'DANA unavailable' } : invoice(request.method);
  });
  assertEquals(attempts, ['DANA', 'QRIS2']);
  assertEquals(result.requestedMethod, 'DANA');
  assertEquals(result.method, 'QRIS');
  assertEquals(result.channel, 'QRIS2');
  assertEquals(isSakurupiahInvoiceUsable(result.method, result.invoice), true);
});

Deno.test('failed GoPay payment retries as Sakurupiah QRIS on the same transaction', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback({ ...params, method: 'GOPAY' }, async (request) => {
    attempts.push(request.method);
    if (request.method === 'GOPAY' || request.method === 'QRIS2') {
      return { success: false, error: 'Unavailable' };
    }
    return invoice(request.method);
  });
  assertEquals(attempts, ['GOPAY', 'QRIS2', 'QRISMU']);
  assertEquals(result.method, 'QRIS');
  assertEquals(result.channel, 'QRISMU');
});

Deno.test('DANA response without a payable link also retries as QRIS', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback(params, async (request) => {
    attempts.push(request.method);
    return request.method === 'DANA'
      ? invoice('DANA', { paymentNo: undefined, checkoutUrl: undefined })
      : invoice(request.method);
  });
  assertEquals(attempts, ['DANA', 'QRIS2']);
  assertEquals(result.method, 'QRIS');
});

Deno.test('usable DANA invoice does not create an unnecessary QRIS invoice', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback(params, async (request) => {
    attempts.push(request.method);
    return invoice(request.method);
  });
  assertEquals(attempts, ['DANA']);
  assertEquals(result.method, 'DANA');
});

Deno.test('failed Sakurupiah QRIS is returned unusable so caller falls to Pakasir', async () => {
  const attempts: SakurupiahMethod[] = [];
  const result = await createSakurupiahWithQrisFallback({ ...params, method: 'QRIS' }, async (request) => {
    attempts.push(request.method);
    return { success: false, error: 'QRIS unavailable' };
  });
  assertEquals(attempts, ['QRIS2', 'QRISMU', 'QRIS']);
  assertEquals(isSakurupiahInvoiceUsable(result.method, result.invoice), false);
});

Deno.test('QRIS success without transaction ID or QR payload remains unusable', () => {
  assertEquals(isSakurupiahInvoiceUsable('QRIS', invoice('QRIS', { trxId: undefined })), false);
  assertEquals(isSakurupiahInvoiceUsable('QRIS', invoice('QRIS', { qrString: '' })), false);
  assertEquals(isSakurupiahInvoiceUsable('QRISMU', invoice('QRISMU', { qrString: '' })), false);
});
