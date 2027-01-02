import { supabase } from "./supabase";

/** Enlaces temporales de los archivos privados, segun su ruta. */
export type Urls = Record<string, string>;

export async function signedUrls(bucket: string, paths: (string | null)[]): Promise<Urls> {
  const wanted = [...new Set(paths.filter((path) => path !== null))];
  if (wanted.length === 0) return {};
  const { data, error } = await supabase.storage.from(bucket).createSignedUrls(wanted, 3600);
  if (error) throw error;
  return Object.fromEntries(
    data.flatMap((file) => (file.path && file.signedUrl ? [[file.path, file.signedUrl]] : [])),
  );
}

export function formatDate(value: string): string {
  return new Date(value).toLocaleString("es-AR", { dateStyle: "short", timeStyle: "short" });
}
