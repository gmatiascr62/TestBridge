"use client";

import { useCallback, useEffect, useState } from "react";
import { supabase } from "../../lib/supabase";
import { SignedIn } from "../SignedIn";
import { OrderCard } from "./OrderCard";

export interface Order {
  test_id: string;
  app_name: string;
  icon_path: string | null;
  test_status: string;
  order_id: string | null;
  /** Texto, para mostrar todos los decimales. */
  amount: string | null;
  chain_id: number | null;
  token_address: string | null;
  recipient: string | null;
  paid: boolean;
  tx_hash: string | null;
}

export default function Payments() {
  return (
    <SignedIn title="Pagar mi prueba" path="/pagos/" intro="Entrá con la misma cuenta con la que publicaste tu app.">
      {(email) => <Orders email={email} />}
    </SignedIn>
  );
}

function Orders({ email }: { email?: string }) {
  const [orders, setOrders] = useState<Order[]>();
  const [failed, setFailed] = useState(false);

  const reload = useCallback(async () => {
    setFailed(false);
    const { data, error } = await supabase.rpc("my_orders");
    if (error) setFailed(true);
    else setOrders(data as Order[]);
  }, []);

  useEffect(() => {
    void reload();
  }, [reload]);

  return (
    <>
      <p className="muted">{email}</p>
      <p className="warning">
        <strong>Versión de prueba.</strong> Se paga con monedas sin valor de la red BNB Smart Chain Testnet.
        No envíes dinero real: se perdería.
      </p>
      {failed && (
        <p className="error" role="alert">
          No pudimos cargar tus apps. Revisá tu conexión <button onClick={reload}>Reintentar</button>
        </p>
      )}
      {!orders && !failed && <p>Cargando…</p>}
      {orders?.length === 0 && <p>No tenés apps aprobadas para pagar.</p>}
      {orders?.map((order) => <OrderCard key={order.test_id} order={order} onReload={reload} />)}
    </>
  );
}
