"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import type { Urls } from "../../lib/shared";
import { supabase } from "../../lib/supabase";
import { Icon } from "../Icon";
import { SignedIn } from "../SignedIn";
import { isWaiting, loadApps, loadProfile, type MyApp, type Profile } from "./data";
import { PublishForm } from "./PublishForm";
import { Testers } from "./Testers";

const STATUS: Record<MyApp["status"], string> = {
  pending_review: "En revisión",
  approved: "Publicada",
  rejected: "Rechazada",
  archived: "Archivada",
};

export default function Developer() {
  return (
    <SignedIn title="Mis apps" path="/desarrollador/" intro="Entrá con Google para publicar tu app y seguir sus pruebas.">
      {(email) => <Account email={email} />}
    </SignedIn>
  );
}

function Account({ email }: { email?: string }) {
  const [profile, setProfile] = useState<Profile>();
  const [failed, setFailed] = useState(false);
  const [saving, setSaving] = useState(false);

  const load = useCallback(async () => {
    setFailed(false);
    try {
      setProfile(await loadProfile());
    } catch {
      setFailed(true);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function confirmAdult() {
    setSaving(true);
    const { error } = await supabase.rpc("confirm_adult");
    if (error) setFailed(true);
    else await load();
    setSaving(false);
  }

  return (
    <>
      <p className="muted">{email}</p>
      {failed && (
        <p className="error" role="alert">
          No pudimos cargar tu cuenta. Revisá tu conexión <button onClick={load}>Reintentar</button>
        </p>
      )}
      {!profile && !failed && <p>Cargando…</p>}
      {profile && profile.status !== "active" && <p>Tu cuenta no está habilitada para usar TestBridge.</p>}
      {profile?.status === "active" && !profile.adult_confirmed_at && (
        <>
          <p>TestBridge es solo para mayores de 18 años.</p>
          <button className="primary" disabled={saving} onClick={confirmAdult}>Confirmo que tengo 18 años o más</button>
        </>
      )}
      {profile?.status === "active" && profile.adult_confirmed_at && <Apps owner={profile.id} />}
    </>
  );
}

function Apps({ owner }: { owner: string }) {
  const [list, setList] = useState<{ apps: MyApp[]; urls: Urls }>();
  const [failed, setFailed] = useState(false);
  const [publishing, setPublishing] = useState(false);
  const [message, setMessage] = useState("");

  const reload = useCallback(async () => {
    setFailed(false);
    try {
      setList(await loadApps(owner));
    } catch {
      setFailed(true);
    }
  }, [owner]);

  useEffect(() => {
    void reload();
  }, [reload]);

  if (publishing) {
    return (
      <PublishForm
        owner={owner}
        onCancel={() => setPublishing(false)}
        onSent={() => {
          setPublishing(false);
          setMessage("¡Listo! Recibimos tu app. Cuando la revisemos, vas a ver el resultado acá.");
          void reload();
        }}
      />
    );
  }

  return (
    <>
      {message && <p role="status"><strong>{message}</strong></p>}
      {failed && (
        <p className="error" role="alert">
          No pudimos cargar tus apps. Revisá tu conexión <button onClick={reload}>Reintentar</button>
        </p>
      )}
      {!list && !failed && <p>Cargando…</p>}
      {list?.apps.length === 0 && <p>Todavía no publicaste ninguna app.</p>}
      {list?.apps.map((app) => (
        <article key={app.id}>
          <div className="app">
            <Icon url={app.icon_path ? list.urls[app.icon_path] : undefined} />
            <div>
              <h3>{app.name}</h3>
              <div className="muted">{app.package_name}</div>
              <strong>{isWaiting(app) ? "Aprobada: falta el pago" : STATUS[app.status]}</strong>
            </div>
          </div>
          {app.rejection_reason && <p>{app.rejection_reason}</p>}
          {isWaiting(app) && <p><Link className="button primary" href="/pagos/">Pagar la prueba</Link></p>}
          {app.status === "approved" && !isWaiting(app) && <Testers appId={app.id} />}
        </article>
      ))}
      <button className="primary" onClick={() => { setMessage(""); setPublishing(true); }}>Publicar una app</button>
    </>
  );
}
