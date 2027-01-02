"use client";

import { useId, useRef, useState, type FormEvent } from "react";
import { supabase } from "../../lib/supabase";
import { ICONS } from "./data";

const ICON_SIZE = 512;
const PACKAGE_NAME = /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$/;

const CHECKLIST = [
  "Mi app abre y funciona.",
  "Tiene política de privacidad.",
  "Completé la ficha y los formularios de Play Console.",
  "Ya creé la prueba cerrada.",
  "Entiendo que los testers reciben un pago, que TestBridge es independiente de Google, que no hay una autorización oficial para este tipo de servicio y que la decisión sobre mi app y mi cuenta es de Google.",
];

// Codigos de submit_app (ver supabase/migrations).
const ERRORS: Record<string, string> = {
  app_duplicate: "Ya enviaste esta app. Buscala en Mis apps.",
  too_many_pending: "Tenés 5 apps en revisión. Esperá la respuesta antes de enviar otra.",
};

interface Props {
  owner: string;
  onCancel: () => void;
  onSent: () => void;
}

export function PublishForm({ owner, onCancel, onSent }: Props) {
  const id = useId();
  const [icon, setIcon] = useState<{ blob: Blob; preview: string }>();
  const [name, setName] = useState("");
  const [packageName, setPackageName] = useState("");
  const [link, setLink] = useState("");
  const [description, setDescription] = useState("");
  const [blocksScreenshots, setBlocksScreenshots] = useState(false);
  const [checked, setChecked] = useState<boolean[]>(CHECKLIST.map(() => false));
  const [sending, setSending] = useState(false);
  const [error, setError] = useState("");
  // Se conserva entre reintentos para no subir dos veces el mismo icono.
  const uploadedPath = useRef<string>(undefined);

  const cleanPackage = packageName.trim();
  const cleanLink = link.trim();
  const linkError = `El enlace no corresponde a ese identificador. Tiene que ser así:\nhttps://play.google.com/apps/testing/${cleanPackage}`;

  async function pickIcon(file?: File) {
    if (!file) return;
    try {
      setIcon(await squareIcon(file));
      uploadedPath.current = undefined;
      setError("");
    } catch {
      setError("No pudimos leer esa imagen. Probá con otra.");
    }
  }

  function problem(): string | undefined {
    if (!icon) return "Elegí el ícono de tu app.";
    if (!name.trim()) return "Escribí el nombre de tu app.";
    if (!PACKAGE_NAME.test(cleanPackage)) return "Revisá el identificador. Tiene que ser como com.empresa.app.";
    if (!cleanLink.startsWith("https://play.google.com/") || !cleanLink.includes(cleanPackage)) return linkError;
    if (!description.trim()) return "Escribí la descripción y las instrucciones para los testers.";
    if (!checked.every(Boolean)) return "Antes de enviarla, confirmá todos los puntos de la lista.";
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    const found = problem();
    setError(found ?? "");
    if (found || !icon) return;
    setSending(true);
    try {
      if (!uploadedPath.current) {
        const path = `${owner}/${crypto.randomUUID()}.png`;
        const upload = await supabase.storage.from(ICONS).upload(path, icon.blob, { contentType: "image/png" });
        if (upload.error) throw upload.error;
        uploadedPath.current = path;
      }
      const { error: failure } = await supabase.rpc("submit_app", {
        p_name: name.trim(),
        p_package_name: cleanPackage,
        p_description: description.trim(),
        p_opt_in_url: cleanLink,
        p_icon_path: uploadedPath.current,
        p_blocks_screenshots: blocksScreenshots,
      });
      if (failure) throw failure;
      onSent();
    } catch (failure) {
      const text = failure instanceof Error ? failure.message : String((failure as { message?: string })?.message);
      const code = Object.keys(ERRORS).find((key) => text.includes(key));
      setError(
        code ? ERRORS[code]
          : text.includes("link_mismatch") ? linkError
            : "No pudimos enviar tu app. Revisá tu conexión y probá de nuevo.",
      );
      setSending(false);
    }
  }

  return (
    <form onSubmit={submit} noValidate>
      <h2>Publicar una app</h2>
      <fieldset className="plain" disabled={sending}>
        <div className="app">
          {icon ? <img className="icon" src={icon.preview} alt="Ícono elegido" /> : <div className="icon" />}
          <div>
            <label htmlFor={`${id}-icon`}>Ícono de la app</label>
            <input id={`${id}-icon`} type="file" accept="image/*" onChange={(event) => pickIcon(event.target.files?.[0])} />
          </div>
        </div>

        <label htmlFor={`${id}-name`}>Nombre de la app</label>
        <input id={`${id}-name`} type="text" value={name} maxLength={100} onChange={(event) => setName(event.target.value)} />

        <label htmlFor={`${id}-package`}>Identificador</label>
        <input id={`${id}-package`} type="text" value={packageName} maxLength={255} autoCapitalize="none" autoCorrect="off"
          spellCheck={false} aria-describedby={`${id}-package-help`} onChange={(event) => setPackageName(event.target.value)} />
        <p className="muted" id={`${id}-package-help`}>Por ejemplo: com.empresa.app</p>

        <label htmlFor={`${id}-link`}>Enlace de la prueba cerrada</label>
        <input id={`${id}-link`} type="url" value={link} maxLength={2048} autoCapitalize="none" autoCorrect="off"
          spellCheck={false} aria-describedby={`${id}-link-help`} onChange={(event) => setLink(event.target.value)} />
        <p className="muted" id={`${id}-link-help`}>Copialo de Play Console. Empieza con https://play.google.com/</p>

        <label htmlFor={`${id}-description`}>Descripción e instrucciones</label>
        <textarea id={`${id}-description`} value={description} maxLength={4000} aria-describedby={`${id}-description-help`}
          onChange={(event) => setDescription(event.target.value)} />
        <p className="muted" id={`${id}-description-help`}>Contá qué hace tu app y qué tienen que probar los testers.</p>

        <label className="option">
          <input type="checkbox" checked={blocksScreenshots} onChange={(event) => setBlocksScreenshots(event.target.checked)} />
          Mi app no permite capturas de pantalla
        </label>

        <fieldset>
          <legend>Antes de enviarla, confirmá</legend>
          {CHECKLIST.map((text, index) => (
            <label className="option" key={text}>
              <input type="checkbox" checked={checked[index]}
                onChange={(event) => setChecked(checked.map((value, i) => (i === index ? event.target.checked : value)))} />
              {text}
            </label>
          ))}
        </fieldset>

        {error && <p className="error" role="alert">{error}</p>}
        <div className="actions">
          <button className="primary" type="submit">{sending ? "Enviando…" : "Enviar a revisión"}</button>
          <button type="button" onClick={onCancel}>Cancelar</button>
        </div>
      </fieldset>
    </form>
  );
}

/** Recorta al centro y deja un PNG de 512 x 512, como pide el servidor. */
async function squareIcon(file: File): Promise<{ blob: Blob; preview: string }> {
  const image = await createImageBitmap(file);
  const side = Math.min(image.width, image.height);
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = ICON_SIZE;
  const context = canvas.getContext("2d")!;
  context.imageSmoothingQuality = "high";
  context.drawImage(image, (image.width - side) / 2, (image.height - side) / 2, side, side, 0, 0, ICON_SIZE, ICON_SIZE);
  image.close();
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/png"));
  if (!blob) throw new Error("icon");
  return { blob, preview: canvas.toDataURL("image/png") };
}
