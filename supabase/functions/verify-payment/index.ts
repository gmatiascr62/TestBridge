// Recibe el pedido y el codigo de la transaccion, la lee en la red y, si es el pago
// correcto, lo confirma en la base. Publicar sin verify_jwt: la identidad la valida
// la base en begin_payment_check, que exige una sesion.
import { checkTransaction, type Order, type Rpc } from "./verify.ts";

const ORIGIN = "https://testbridge.gmatiascr62.workers.dev";
const URL_BASE = Deno.env.get("SUPABASE_URL")!;

// Solo redes de prueba. Son nodos publicos y gratuitos: si uno falla, se usa el siguiente.
const NODES: Record<number, string[]> = {
  97: [
    "https://data-seed-prebsc-1-s1.bnbchain.org:8545",
    "https://bsc-testnet-rpc.publicnode.com",
    "https://bnb-testnet.api.onfinality.io/public",
  ],
};

const CORS = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST",
  Vary: "Origin",
};

const reply = (body: unknown, status = 200) => Response.json(body, { status, headers: CORS });

const nodeRpc = (url: string): Rpc => async (method, params) => {
  const response = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
    signal: AbortSignal.timeout(8000),
  });
  const body = await response.json();
  if (!response.ok || body.error || body.result === undefined) throw new Error(`rpc ${method}`);
  return body.result;
};

function secretHeaders(): Record<string, string> {
  const keys = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (keys) return { apikey: JSON.parse(keys).default };
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  return { apikey: legacy, Authorization: `Bearer ${legacy}` };
}

const CODES = ["order_closed", "invalid_hash", "tx_used", "too_many_checks", "wrong_amount", "too_old", "profile_not_allowed"];

/** Devuelve los datos, o el codigo de error conocido que respondio la base. */
async function callDatabase(name: string, headers: Record<string, string>, body: unknown) {
  const response = await fetch(`${URL_BASE}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const text = await response.text();
  if (response.ok) return { data: text ? JSON.parse(text) : null };
  const code = CODES.find((known) => text.includes(known));
  if (code) return { code };
  if (response.status === 401 || response.status === 403) return { code: "profile_not_allowed" };
  throw new Error(`${name} ${response.status}`);
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  if (request.method !== "POST") return reply({ result: "error" }, 405);
  try {
    const { order_id, tx_hash } = await request.json().catch(() => ({}));
    if (typeof order_id !== "string" || typeof tx_hash !== "string") return reply({ result: "invalid_hash" }, 400);
    const hash = tx_hash.trim().toLowerCase();

    const started = await callDatabase(
      "begin_payment_check",
      {
        apikey: request.headers.get("apikey") ?? "",
        Authorization: request.headers.get("Authorization") ?? "",
      },
      { p_order_id: order_id, p_tx_hash: hash },
    );
    if (started.code) return reply({ result: started.code });
    const order = started.data as Order;

    let check;
    for (const node of NODES[order.chain_id] ?? []) {
      try {
        check = await checkTransaction(nodeRpc(node), order, hash);
        // Un nodo atrasado puede no conocerla todavia.
        if (check.result !== "not_found") break;
      } catch (error) {
        console.error(new URL(node).hostname, String(error));
      }
    }
    if (!check) return reply({ result: "network_error" });
    if (check.result !== "ok") return reply(check);

    const confirmed = await callDatabase("confirm_payment", secretHeaders(), {
      p_order_id: order_id,
      p_tx_hash: hash,
      p_from: check.from,
      p_amount: order.amount,
      p_block: check.block,
      p_block_time: new Date(check.time * 1000).toISOString(),
    });
    return reply({ result: confirmed.code ?? "paid" });
  } catch (error) {
    console.error(String(error));
    return reply({ result: "error" }, 500);
  }
});
