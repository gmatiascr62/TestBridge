import { supabase } from "../../lib/supabase";

export interface PendingApp {
  app_id: string;
  name: string;
  package_name: string;
  description: string;
  icon_path: string | null;
  blocks_screenshots: boolean;
  opt_in_url: string | null;
  created_at: string;
  used_by_others: boolean;
}

export interface TestDay {
  number: number;
  date: string;
  seconds: number;
  accepted: boolean;
  needs_review: boolean;
  kind: "screenshot" | "alternative" | null;
  note: string | null;
  path: string | null;
}

export interface TestCase {
  assignment_id: string;
  app_name: string;
  package_name: string;
  icon_path: string | null;
  blocks_screenshots: boolean;
  available: boolean;
  tester_number: number;
  enrolled_on: string;
  submitted_at: string;
  developer_accepted: boolean;
  can_be_approved: boolean;
  days: TestDay[];
  feedback: {
    kind: "intermediate" | "final";
    worked: string | null;
    failed: string | null;
    improve: string | null;
  }[];
  objection: { reason: string; details: string; created_at: string; reply: string | null } | null;
}

/** Enlaces temporales de los archivos privados, segun su ruta. */
export type Urls = Record<string, string>;

export interface Panel {
  apps: PendingApp[];
  cases: TestCase[];
  urls: Urls;
}

async function signedUrls(bucket: string, paths: (string | null)[]): Promise<Urls> {
  const wanted = [...new Set(paths.filter((path) => path !== null))];
  if (wanted.length === 0) return {};
  const { data, error } = await supabase.storage.from(bucket).createSignedUrls(wanted, 3600);
  if (error) throw error;
  return Object.fromEntries(
    data.flatMap((file) => (file.path && file.signedUrl ? [[file.path, file.signedUrl]] : [])),
  );
}

export async function loadPanel(): Promise<Panel | "denied"> {
  const access = await supabase.rpc("is_admin");
  if (access.error) throw access.error;
  if (access.data !== true) return "denied";
  const [appRows, caseRows] = await Promise.all([supabase.rpc("admin_apps"), supabase.rpc("admin_cases")]);
  if (appRows.error) throw appRows.error;
  if (caseRows.error) throw caseRows.error;
  const apps = appRows.data as PendingApp[];
  const cases = caseRows.data as TestCase[];
  const [icons, captures] = await Promise.all([
    signedUrls("testbridge-app-icons", [...apps, ...cases].map((item) => item.icon_path)),
    signedUrls("testbridge-screenshots", cases.flatMap((item) => item.days.map((day) => day.path))),
  ]);
  return { apps, cases, urls: { ...icons, ...captures } };
}

export function formatDate(value: string): string {
  return new Date(value).toLocaleString("es-AR", { dateStyle: "short", timeStyle: "short" });
}
