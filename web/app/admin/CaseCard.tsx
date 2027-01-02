"use client";

import { formatDate, type Urls } from "../../lib/shared";
import { supabase } from "../../lib/supabase";
import { Icon } from "../Icon";
import type { TestCase } from "./data";
import { Decision } from "./Decision";

const REASONS: Record<string, string> = {
  meaningless_feedback: "El feedback no tiene sentido",
  not_used: "No parece haber usado la app",
  other: "Otro motivo",
};

interface Props {
  item: TestCase;
  urls: Urls;
  onDecided: (message: string) => Promise<void>;
  onReload: () => Promise<void>;
}

export function CaseCard({ item, urls, onDecided, onReload }: Props) {
  const accepted = item.days.filter((day) => day.accepted);
  const evidence = item.days.filter((day) => day.path !== null);
  const done = new Set(accepted.map((day) => day.number));
  const { objection } = item;
  const noReply = objection !== null && objection.reply === null;

  return (
    <article>
      <div className="app">
        <Icon url={item.icon_path ? urls[item.icon_path] : undefined} />
        <div>
          <h3>{item.app_name}</h3>
          <div className="muted">Tester {item.tester_number} · terminada el {formatDate(item.submitted_at)}</div>
        </div>
      </div>

      <h4>Por qué está acá</h4>
      {objection && (
        <dl>
          <dt>Objeción del desarrollador: {REASONS[objection.reason] ?? objection.reason}</dt>
          <dd>{objection.details}</dd>
          <dt>Respuesta del tester</dt>
          <dd>{objection.reply ?? "Todavía no respondió."}</dd>
        </dl>
      )}
      {item.days.some((day) => day.needs_review) && (
        <p>Mandó una evidencia alternativa y el desarrollador no había avisado que su app bloquea las capturas.</p>
      )}
      {!item.available && <p>La app o la prueba ya no está disponible.</p>}
      {!item.can_be_approved && (
        <p className="warning">No cumple los mínimos (12 días, 2 capturas y 2 feedbacks): no se puede aprobar.</p>
      )}
      {item.developer_accepted && <p>El desarrollador la aceptó.</p>}

      <h4>Días cumplidos: {accepted.length} de 14</h4>
      <ol className="days">
        {Array.from({ length: 14 }, (_, index) => index + 1).map((day) => (
          <li key={day} className={done.has(day) ? "done" : undefined}
            aria-label={`Día ${day}: ${done.has(day) ? "cumplido" : "sin actividad válida"}`}>
            {day}
          </li>
        ))}
      </ol>

      <h4>Capturas: {evidence.length} de 2</h4>
      <div className="captures">
        {evidence.map((day) => {
          const url = urls[day.path!];
          return (
            <figure key={day.number}>
              {url ? (
                <a href={url} target="_blank" rel="noopener noreferrer">
                  <img src={url} alt={`Captura del día ${day.number}`} />
                </a>
              ) : (
                <p className="error">No se encontró el archivo.</p>
              )}
              <figcaption className="muted">
                Día {day.number}{day.kind === "alternative" && " · alternativa"}
                {!day.accepted && " · día no válido"}
                {day.note && <><br />{day.note}</>}
              </figcaption>
            </figure>
          );
        })}
      </div>

      {item.feedback.map((feedback) => (
        <section key={feedback.kind}>
          <h4>{feedback.kind === "final" ? "Feedback final" : "Feedback intermedio"}</h4>
          <dl>
            <dt>¿Qué funcionó bien?</dt><dd>{feedback.worked}</dd>
            <dt>¿Qué falló?</dt><dd>{feedback.failed}</dd>
            <dt>¿Qué mejorarías?</dt><dd>{feedback.improve}</dd>
          </dl>
        </section>
      ))}

      <Decision
        reasonAlways
        askFault
        canApprove={item.can_be_approved}
        reasonHelp="Lo leen el tester y el desarrollador."
        warning={noReply ? "El tester todavía no respondió la objeción y, si decidís ahora, ya no va a poder." : undefined}
        decide={async (approve, reason, fault) =>
          (await supabase.rpc("admin_decide_test", {
            p_assignment_id: item.assignment_id,
            p_approve: approve,
            p_reason: reason,
            p_reply_seen: objection !== null && objection.reply !== null,
            p_fault: fault,
          })).error
        }
        onDecided={(approve) =>
          onDecided(`${item.app_name}, Tester ${item.tester_number}: ${approve ? "aprobada" : "rechazada"}.`)
        }
        onReload={onReload}
      />
    </article>
  );
}
