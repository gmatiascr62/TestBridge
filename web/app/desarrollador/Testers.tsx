"use client";

import { useCallback, useEffect, useId, useState } from "react";
import { formatDate } from "../../lib/shared";
import { supabase } from "../../lib/supabase";
import { loadTesters, type Feedback, type Tester } from "./data";

const REASONS: Record<string, string> = {
  meaningless_feedback: "El feedback no tiene sentido",
  not_used: "No parece haber usado la app",
  other: "Otro motivo",
};

function statusText(tester: Tester): string {
  switch (tester.status) {
    case "active": return `Día ${tester.day_number} de 14`;
    case "approved": return "Aprobada";
    case "rejected": return "Rechazada";
    case "submitted": return tester.can_review ? "Terminada: falta tu revisión" : "La está revisando TestBridge";
    default: return "Sin completar";
  }
}

export function Testers({ appId }: { appId: string }) {
  const [list, setList] = useState<{ testers: Tester[]; feedback: Feedback[] }>();
  const [failed, setFailed] = useState(false);

  const reload = useCallback(async () => {
    setFailed(false);
    try {
      setList(await loadTesters(appId));
    } catch {
      setFailed(true);
    }
  }, [appId]);

  useEffect(() => {
    void reload();
  }, [reload]);

  return (
    <>
      {failed && (
        <p className="error" role="alert">
          No pudimos cargar los testers. Revisá tu conexión <button onClick={reload}>Reintentar</button>
        </p>
      )}
      {!list && !failed && <p>Cargando testers…</p>}
      {list?.testers.length === 0 && <p>Todavía no hay testers en marcha.</p>}
      {list?.testers.map((tester) => (
        <details key={tester.assignment_id} open={tester.can_review}>
          <summary>Tester {tester.tester_number} · {statusText(tester)}</summary>
          <p>Días cumplidos: {tester.completed_days} de 14 · Capturas: {tester.evidence_count} de 2</p>
          {list.feedback
            .filter((item) => item.tester_number === tester.tester_number)
            // Primero el intermedio y despues el final.
            .sort((a, b) => Number(a.kind === "final") - Number(b.kind === "final"))
            .map((item) => <FeedbackText key={item.kind} feedback={item} />)}
          {tester.objection_reason && (
            <dl>
              <dt>Objeción</dt>
              <dd>{REASONS[tester.objection_reason] ?? REASONS.other}{"\n"}{tester.objection_details}</dd>
              {tester.objection_reply && <><dt>Respuesta del tester</dt><dd>{tester.objection_reply}</dd></>}
            </dl>
          )}
          {tester.decision_reason && <dl><dt>Decisión de TestBridge</dt><dd>{tester.decision_reason}</dd></dl>}
          {tester.can_review && <Review tester={tester} onReload={reload} />}
        </details>
      ))}
    </>
  );
}

function FeedbackText({ feedback }: { feedback: Feedback }) {
  return (
    <>
      <h4>{feedback.kind === "final" ? "Feedback final" : "Feedback intermedio"}</h4>
      <dl>
        <dt>¿Qué funcionó bien?</dt><dd>{feedback.worked}</dd>
        <dt>¿Qué falló?</dt><dd>{feedback.failed}</dd>
        <dt>¿Qué mejorarías?</dt><dd>{feedback.improve}</dd>
      </dl>
    </>
  );
}

function Review({ tester, onReload }: { tester: Tester; onReload: () => Promise<void> }) {
  const id = useId();
  const [step, setStep] = useState<"start" | "accept" | "object">("start");
  const [reason, setReason] = useState("");
  const [details, setDetails] = useState("");
  const [working, setWorking] = useState(false);
  const [error, setError] = useState("");

  async function send(accept: boolean) {
    if (!accept && (!reason || details.trim().length < 20)) {
      setError("Elegí un motivo y explicalo con al menos 20 letras.");
      return;
    }
    setWorking(true);
    setError("");
    const { error: failure } = await supabase.rpc("review_test", {
      p_assignment_id: tester.assignment_id,
      p_accept: accept,
      ...(accept ? {} : { p_reason: reason, p_details: details.trim() }),
    });
    if (failure) {
      setError(failure.message.includes("review_closed")
        ? "Esta prueba ya no se puede revisar."
        : "No pudimos completar la acción. Revisá tu conexión y probá de nuevo.");
    }
    // Tambien se actualiza si fallo: el plazo pudo haber vencido.
    await onReload();
    setWorking(false);
  }

  return (
    <>
      {tester.review_until && (
        <p className="warning">Si no la revisás antes del {formatDate(tester.review_until)}, se aprueba sola.</p>
      )}
      {step === "start" && (
        <div className="actions">
          <button className="primary" onClick={() => setStep("accept")}>Aceptar</button>
          <button onClick={() => setStep("object")}>Objetar</button>
        </div>
      )}
      {step === "accept" && (
        <>
          <p><strong>¿Aceptar esta prueba?</strong> Después no vas a poder objetarla.</p>
          <div className="actions">
            <button className="primary" disabled={working} onClick={() => send(true)}>Sí, aceptar</button>
            <button disabled={working} onClick={() => setStep("start")}>Cancelar</button>
          </div>
        </>
      )}
      {step === "object" && (
        <>
          <p>Elegí un motivo y explicalo. El tester lo va a leer y puede responder. Que el feedback sea negativo no es un motivo válido.</p>
          <fieldset disabled={working}>
            <legend>Motivo</legend>
            {Object.entries(REASONS).map(([value, text]) => (
              <label className="option" key={value}>
                <input type="radio" name={`${id}-reason`} checked={reason === value} onChange={() => setReason(value)} />
                {text}
              </label>
            ))}
          </fieldset>
          <label htmlFor={id}>Explicá el motivo</label>
          <textarea id={id} value={details} maxLength={1000} disabled={working} onChange={(event) => setDetails(event.target.value)} />
          <div className="actions">
            <button className="primary" disabled={working} onClick={() => send(false)}>Enviar objeción</button>
            <button disabled={working} onClick={() => { setStep("start"); setError(""); }}>Cancelar</button>
          </div>
        </>
      )}
      {error && <p className="error" role="alert">{error}</p>}
    </>
  );
}
