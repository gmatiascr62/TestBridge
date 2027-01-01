// node --test supabase/functions/verify-payment/verify.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { checkTransaction, toUnits, type Order } from "./verify.ts";

const topic = (address: string) => `0x${"0".repeat(24)}${address.slice(2)}`;
const TOKEN = `0x${"1".repeat(40)}`, MINE = `0x${"ab".repeat(20)}`, PAYER = `0x${"c".repeat(40)}`;
const TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef";
const order: Order = {
  chain_id: 97, token_address: TOKEN, token_decimals: 18, recipient: MINE,
  amount: "16.0037", confirmations: 15, created_at: 1000,
};
const transfer = (x: { token?: string; to?: string; amount?: string; event?: string } = {}) => ({
  address: x.token ?? TOKEN,
  topics: [x.event ?? TRANSFER, topic(PAYER), topic(x.to ?? MINE)],
  data: `0x${toUnits(x.amount ?? "16.0037", 18).toString(16).padStart(64, "0")}`,
});

function run(x: { logs?: unknown[]; status?: string; latest?: number; time?: number; chain?: number; missing?: boolean } = {}) {
  const answers: Record<string, unknown> = {
    eth_chainId: `0x${(x.chain ?? 97).toString(16)}`,
    eth_getTransactionReceipt: x.missing ? null : { status: x.status ?? "0x1", blockNumber: "0x64", logs: x.logs ?? [transfer()] },
    eth_blockNumber: `0x${(x.latest ?? 114).toString(16)}`,
    eth_getBlockByNumber: { timestamp: `0x${(x.time ?? 2000).toString(16)}` },
  };
  return checkTransaction(async (method) => answers[method], order, "0x0").then((check) => check);
}

test("acepta el pago exacto", async () => {
  assert.deepEqual(await run(), { result: "ok", from: PAYER, block: 100, time: 2000 });
  assert.equal((await run({ logs: [transfer({ to: PAYER }), transfer({ token: TOKEN.toUpperCase().replace("0X", "0x") })] })).result, "ok");
});
test("rechaza lo que no corresponde", async () => {
  const cases: [Parameters<typeof run>[0], string][] = [
    [{ missing: true }, "not_found"],
    [{ status: "0x0" }, "failed"],
    [{ logs: [] }, "wrong_transfer"],
    [{ logs: [transfer({ token: PAYER })] }, "wrong_transfer"],
    [{ logs: [transfer({ to: PAYER })] }, "wrong_transfer"],
    [{ logs: [transfer({ event: `0x${"0".repeat(64)}` })] }, "wrong_transfer"],
    [{ logs: [transfer(), transfer()] }, "wrong_transfer"],
    [{ logs: [transfer({ amount: "16" })] }, "wrong_amount"],
    [{ logs: [transfer({ amount: "16.003700000000000001" })] }, "wrong_amount"],
    [{ latest: 113 }, "unconfirmed"],
    [{ time: 900 }, "too_old"],
  ];
  for (const [input, expected] of cases) assert.equal((await run(input)).result, expected, JSON.stringify(input));
  await assert.rejects(run({ chain: 56 }));
});
test("convierte montos sin perder precision", () => {
  assert.equal(toUnits("16.0037", 18), 16003700000000000000n);
  assert.equal(toUnits("16", 6), 16000000n);
  assert.throws(() => toUnits("16.00371", 4));
  assert.throws(() => toUnits("-1", 18));
});
