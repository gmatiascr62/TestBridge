"use client";

import { useCallback, useEffect, useState } from "react";
import { SignedIn } from "../SignedIn";
import { AppCard } from "./AppCard";
import { CaseCard } from "./CaseCard";
import { loadPanel, type Panel } from "./data";

export default function Admin() {
  return (
    <SignedIn title="Panel de TestBridge" path="/admin/" intro="Acceso solo para la administración de TestBridge.">
      {(email) => <Dashboard email={email} />}
    </SignedIn>
  );
}

function Dashboard({ email }: { email?: string }) {
  const [panel, setPanel] = useState<Panel | "denied">();
  const [failed, setFailed] = useState(false);
  const [notice, setNotice] = useState("");

  const reload = useCallback(async () => {
    setFailed(false);
    try {
      setPanel(await loadPanel());
    } catch {
      setFailed(true);
    }
  }, []);

  useEffect(() => {
    void reload();
  }, [reload]);

  async function decided(message: string) {
    setNotice(message);
    await reload();
  }

  return (
    <>
      {failed && (
        <p className="error" role="alert">
          No pudimos conectarnos. Revisá tu conexión <button onClick={reload}>Reintentar</button>
        </p>
      )}
      {!panel && !failed && <p>Cargando…</p>}
      {panel === "denied" && <p className="error">Esta cuenta ({email}) no tiene acceso al panel.</p>}
      <p role="status">{notice}</p>
      {panel && panel !== "denied" && (
        <>
          <h2>Pruebas para decidir ({panel.cases.length})</h2>
          {panel.cases.length === 0 && <p className="muted">No hay pruebas esperando tu decisión.</p>}
          {panel.cases.map((item) => (
            <CaseCard key={item.assignment_id} item={item} urls={panel.urls} onDecided={decided} onReload={reload} />
          ))}
          <h2>Apps para revisar ({panel.apps.length})</h2>
          {panel.apps.length === 0 && <p className="muted">No hay apps esperando revisión.</p>}
          {panel.apps.map((app) => (
            <AppCard key={app.app_id} app={app} urls={panel.urls} onDecided={decided} onReload={reload} />
          ))}
        </>
      )}
    </>
  );
}
