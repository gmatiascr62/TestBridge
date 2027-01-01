// Comprueba en la red que una transaccion sea el pago de un pedido. Sin claves ni escrituras.

export interface Order {
  chain_id: number;
  token_address: string;
  token_decimals: number;
  recipient: string;
  /** Texto decimal, para no perder precision. */
  amount: string;
  confirmations: number;
  /** Segundos desde 1970. */
  created_at: number;
}

export type Rpc = (method: string, params: unknown[]) => Promise<unknown>;

export type Check =
  | { result: "not_found" | "failed" | "wrong_transfer" | "wrong_amount" | "too_old" }
  | { result: "unconfirmed"; confirmations: number; needed: number }
  | { result: "ok"; from: string; block: number; time: number };

interface Log {
  address: string;
  topics: string[];
  data: string;
}

interface Receipt {
  status: string;
  blockNumber: string;
  logs: Log[];
}

// keccak256("Transfer(address,address,uint256)")
const TRANSFER = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef";

export function toUnits(amount: string, decimals: number): bigint {
  const [whole, fraction = ""] = amount.split(".");
  if (!/^\d+$/.test(whole) || !/^\d*$/.test(fraction) || fraction.length > decimals) {
    throw new Error("invalid amount");
  }
  return BigInt(whole + fraction.padEnd(decimals, "0"));
}

const addressOf = (topic: string) => `0x${topic.slice(-40)}`.toLowerCase();

export async function checkTransaction(rpc: Rpc, order: Order, hash: string): Promise<Check> {
  if (Number(await rpc("eth_chainId", [])) !== order.chain_id) throw new Error("wrong chain");
  const receipt = (await rpc("eth_getTransactionReceipt", [hash])) as Receipt | null;
  if (!receipt?.blockNumber) return { result: "not_found" };
  if (receipt.status !== "0x1") return { result: "failed" };

  // El evento debe ser del contrato de USDT: cualquier otro puede imitarlo.
  const transfers = receipt.logs.filter((log) =>
    log.address.toLowerCase() === order.token_address && log.topics.length === 3 &&
    log.topics[0].toLowerCase() === TRANSFER && addressOf(log.topics[2]) === order.recipient
  );
  if (transfers.length !== 1) return { result: "wrong_transfer" };
  if (BigInt(transfers[0].data) !== toUnits(order.amount, order.token_decimals)) {
    return { result: "wrong_amount" };
  }

  const block = Number(receipt.blockNumber);
  const confirmations = Number(await rpc("eth_blockNumber", [])) - block + 1;
  if (confirmations < order.confirmations) {
    return { result: "unconfirmed", confirmations: Math.max(confirmations, 0), needed: order.confirmations };
  }
  const header = (await rpc("eth_getBlockByNumber", [receipt.blockNumber, false])) as { timestamp: string } | null;
  if (!header) return { result: "not_found" };
  const time = Number(header.timestamp);
  if (time < order.created_at - 60) return { result: "too_old" };
  return { result: "ok", from: addressOf(transfers[0].topics[1]), block, time };
}
