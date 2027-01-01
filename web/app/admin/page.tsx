"use client";

import type { Session } from "@supabase/supabase-js";
import { useCallback, useEffect, useState } from "react";
import { supabase } from "../../lib/supabase";
import { AppCard } from "./AppCard";
import { CaseCard } from "./CaseCard";
import { loadPanel, type Panel } from "./data";

export default function Admin() {
  // undefined mientras se averigua si hay una sesion guardada.
  const [session, setSession] = useState<Session | null>();

  useEffect(() => {
    const { data } = supabase.auth.onAuthStateChange((_event, next) => setSession(next));
    return () => data.subscription.unsubscribe();
  }, []);

  return (
    <>
      <header>
        <h1>Panel de TestBridge</h1>
        {session && <button onClick={() => supabase.auth.signOut({ scope: "local" })}>Salir</button>}
      </header>
      {session === undefined && <p>Cargando…</p>}
      {session === null && <SignIn />}
      {/* La clave descarta los datos y los pedidos en curso al cambiar de cuenta. */}
      {session && <Dashboard key={session.user.id} email={session.user.email} />}
    </>
  );
}

function SignIn() {
  const [failed, setFailed] = useState(false);

  async function signIn() {
    setFailed(false);
    const { error } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: `${window.location.origin}/admin/`,
        queryParams: { prompt: "select_account" },
      },
    });
    if (error) setFailed(true);
  }

  return (
    <>
      <p>Acceso solo para la administración de TestBridge.</p>
      <button className="primary" onClick={signIn}>Entrar con Google</button>
      {failed && <p className="error" role="alert">No pudimos conectarnos. Revisá tu conexión y probá de nuevo.</p>}
    </>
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
