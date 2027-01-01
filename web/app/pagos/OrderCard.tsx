"use client";

import { useId, useState } from "react";
import { supabase } from "../../lib/supabase";
import type { Order } from "./page";

const MESSAGES: Record<string, string> = {
  not_found: "Todavía no encontramos esa transacción. Esperá un minuto y probá de nuevo. Si sigue igual, fijate que sea de la red de prueba.",
  failed: "Esa transacción falló en la red: no se envió nada.",
  wrong_transfer: "Esa transacción no envió el USDT de prueba a la dirección de este pedido.",
  wrong_amount: "El monto enviado no es el de este pedido. Tiene que llegar exacto, con todos los decimales.",
  too_old: "Esa transacción es anterior al pedido.",
  tx_used: "Esa transacción ya se usó para otro pago.",
  invalid_hash: "Ese código no es válido. Empieza con 0x y tiene 66 caracteres.",
  too_many_checks: "Hiciste muchos intentos. Esperá una hora y probá de nuevo.",
  order_closed: "Este pedido ya no está pendiente.",
  order_unavailable: "Esta prueba ya no se puede pagar.",
  payments_closed: "Los pagos todavía no están habilitados.",
  profile_not_allowed: "Tu cuenta no puede pagar. Entrá primero a la app y confirmá tu edad.",
  network_error: "No pudimos consultar la red. Probá de nuevo en unos minutos.",
};
const GENERIC = "No pudimos completar la operación. Probá de nuevo.";

export function OrderCard({ order, onReload }: { order: Order; onReload: () => Promise<void> }) {
  const id = useId();
  const [hash, setHash] = useState("");
  const [working, setWorking] = useState(false);
  const [error, setError] = useState("");

  async function createOrder() {
    setWorking(true);
    setError("");
    const { error: failure } = await supabase.rpc("create_order", { p_test_id: order.test_id });
    if (failure) setError(MESSAGES[Object.keys(MESSAGES).find((code) => failure.message.includes(code)) ?? ""] ?? GENERIC);
    else await onReload();
    setWorking(false);
  }

  async function verify() {
    // Sirve tambien pegar el enlace del explorador.
    const code = hash.match(/0x[0-9a-fA-F]{64}(?![0-9a-fA-F])/)?.[0];
    if (!code) {
      setError(MESSAGES.invalid_hash);
      return;
    }
    setWorking(true);
    setError("");
    const { data, error: failure } = await supabase.functions.invoke("verify-payment", {
      body: { order_id: order.order_id, tx_hash: code },
    });
    if (failure) setError(GENERIC);
    else if (data.result === "paid") await onReload();
    else if (data.result === "unconfirmed") {
      setError(`La encontramos. Falta que la red la confirme (${data.confirmations} de ${data.needed}). Probá de nuevo en un minuto.`);
    } else {
      setError(MESSAGES[data.result] ?? GENERIC);
      if (data.result === "order_closed") await onReload();
    }
    setWorking(false);
  }

  return (
    <article>
      <h3>{order.app_name}</h3>
      {order.paid ? (
        <>
          <p><strong>Pago confirmado.</strong> Tu prueba ya está abierta a los testers.</p>
          <p className="muted">
            {order.amount} USDT de prueba ·{" "}
            <a href={`https://testnet.bscscan.com/tx/${order.tx_hash}`} target="_blank" rel="noopener noreferrer">Ver la transacción</a>
          </p>
        </>
      ) : !order.order_id ? (
        <>
          <p>15 testers durante 14 días: 16 USDT de prueba, más una fracción de centavo que identifica tu pago.</p>
          <div className="actions">
            <button className="primary" disabled={working} onClick={createOrder}>Crear el pedido</button>
          </div>
        </>
      ) : (
        <>
          <h4>1. Enviá este monto exacto</h4>
          <Copy label="Monto en USDT" value={order.amount!} />
          <p className="muted">Tiene que llegar completo. Si tu billetera descuenta una comisión del envío, no va a coincidir.</p>
          <h4>2. A esta dirección</h4>
          <Copy label="Dirección" value={order.recipient!} />
          <Copy label="Contrato del USDT de prueba" value={order.token_address!} />
          <p className="muted">Red: BNB Smart Chain Testnet (número {order.chain_id}).</p>
          <h4>3. Pegá el código de la transacción</h4>
          <label htmlFor={id}>Código o enlace (empieza con 0x)</label>
          <textarea id={id} value={hash} maxLength={300} disabled={working} autoCapitalize="none" autoCorrect="off"
            spellCheck={false} onChange={(event) => setHash(event.target.value)} />
          <div className="actions">
            <button className="primary" disabled={working} onClick={verify}>
              {working ? "Verificando…" : "Verificar el pago"}
            </button>
          </div>
        </>
      )}
      {error && <p className="error" role="alert">{error}</p>}
    </article>
  );
}

function Copy({ label, value }: { label: string; value: string }) {
  const [copied, setCopied] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
    } catch {
      // Sin permiso para copiar: el texto queda a la vista para seleccionarlo.
    }
  }

  return (
    <div className="copy">
      <div>
        <div className="muted">{label}</div>
        <code>{value}</code>
      </div>
      <button onClick={copy} aria-label={`Copiar ${label.toLowerCase()}`}>{copied ? "Copiado" : "Copiar"}</button>
    </div>
  );
}
