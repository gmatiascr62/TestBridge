"use client";

import { supabase } from "../../lib/supabase";
import { formatDate, type PendingApp, type Urls } from "./data";
import { Decision } from "./Decision";

interface Props {
  app: PendingApp;
  urls: Urls;
  onDecided: (message: string) => Promise<void>;
  onReload: () => Promise<void>;
}

export function AppCard({ app, urls, onDecided, onReload }: Props) {
  return (
    <article>
      <div className="app">
        <Icon url={app.icon_path ? urls[app.icon_path] : undefined} />
        <div>
          <h3>{app.name}</h3>
          <div className="muted">{app.package_name}</div>
          <div className="muted">Enviada el {formatDate(app.created_at)}</div>
        </div>
      </div>
      {app.used_by_others && (
        <p className="warning">Otra cuenta publicó una app con este mismo identificador. Revisá quién es el dueño.</p>
      )}
      <p>{app.description}</p>
      <p className="muted">{app.blocks_screenshots ? "Avisó que bloquea las capturas." : "Permite capturas."}</p>
      {app.opt_in_url && (
        <p><a href={app.opt_in_url} target="_blank" rel="noopener noreferrer">Abrir el enlace de la prueba</a></p>
      )}
      <p className="muted">Al aprobarla, el desarrollador puede pagar. La prueba se abre a los testers cuando se confirma el pago.</p>
      <Decision
        reasonAlways={false}
        reasonHelp="Solo hace falta para rechazar. Lo lee el desarrollador."
        decide={async (approve, reason) =>
          (await supabase.rpc("admin_decide_app", {
            p_app_id: app.app_id,
            p_approve: approve,
            p_reason: reason || null,
          })).error
        }
        onDecided={(approve) => onDecided(`${app.name}: ${approve ? "aprobada" : "rechazada"}.`)}
        onReload={onReload}
      />
    </article>
  );
}

export function Icon({ url }: { url?: string }) {
  return url ? <img className="icon" src={url} alt="" /> : <div className="icon" />;
}
