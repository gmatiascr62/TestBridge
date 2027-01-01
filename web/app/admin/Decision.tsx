"use client";

import { useId, useState } from "react";

const ERRORS: Record<string, string> = {
  reply_arrived: "El tester acaba de responder. Actualizá la lista y leé su respuesta antes de decidir.",
  already_decided: "Este caso ya no espera una decisión. Actualizá la lista.",
  requirements_missing: "No se puede aprobar: la prueba no cumple los requisitos mínimos.",
  not_admin: "Esta cuenta ya no tiene acceso al panel.",
};

interface Props {
  /** El motivo de una aprobacion solo se pide en las pruebas. */
  reasonAlways: boolean;
  canApprove?: boolean;
  reasonHelp: string;
  warning?: string;
  decide: (approve: boolean, reason: string) => Promise<{ message: string } | null>;
  onDecided: (approve: boolean) => Promise<void>;
  onReload: () => Promise<void>;
}

export function Decision({ reasonAlways, canApprove = true, reasonHelp, warning, decide, onDecided, onReload }: Props) {
  const id = useId();
  const [reason, setReason] = useState("");
  const [choice, setChoice] = useState<boolean | null>(null);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState("");
  const [stale, setStale] = useState(false);

  function choose(approve: boolean) {
    if ((reasonAlways || !approve) && reason.trim().length < 10) {
      setError("Escribí el motivo, con al menos 10 letras.");
      return;
    }
    setError("");
    setChoice(approve);
  }

  async function confirm(approve: boolean) {
    setSending(true);
    const failure = await decide(approve, reason.trim());
    if (failure) {
      const code = Object.keys(ERRORS).find((key) => failure.message.includes(key));
      setError(code ? ERRORS[code] : "No pudimos guardar la decisión. Probá de nuevo.");
      // Sin codigo conocido pudo haberse guardado igual: conviene actualizar.
      setStale(code !== "requirements_missing");
      setChoice(null);
    } else {
      await onDecided(approve);
    }
    setSending(false);
  }

  async function refresh() {
    setError("");
    setStale(false);
    await onReload();
  }

  return (
    <>
      <label htmlFor={id}>Motivo</label>
      <p className="muted" id={`${id}-help`}>{reasonHelp}</p>
      <textarea
        id={id}
        aria-describedby={`${id}-help`}
        value={reason}
        maxLength={1000}
        disabled={sending || choice !== null}
        onChange={(event) => setReason(event.target.value)}
      />
      {error && (
        <p className="error" role="alert">{error}</p>
      )}
      {stale && <button onClick={refresh}>Actualizar</button>}
      {choice === null ? (
        <div className="actions">
          <button className="primary" disabled={!canApprove} onClick={() => choose(true)}>Aprobar</button>
          <button onClick={() => choose(false)}>Rechazar</button>
        </div>
      ) : (
        <div role="alertdialog" aria-label="Confirmar decisión">
          <p className="warning">
            {warning && `${warning}\n`}
            {choice ? "¿Aprobar?" : "¿Rechazar?"} Después no se puede cambiar.
          </p>
          <div className="actions">
            <button className="primary" disabled={sending} onClick={() => confirm(choice)}>
              {choice ? "Sí, aprobar" : "Sí, rechazar"}
            </button>
            <button disabled={sending} onClick={() => setChoice(null)}>Cancelar</button>
          </div>
        </div>
      )}
    </>
  );
}
