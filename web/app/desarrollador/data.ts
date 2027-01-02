import { signedUrls, type Urls } from "../../lib/shared";
import { supabase } from "../../lib/supabase";

export interface Profile {
  id: string;
  status: string;
  adult_confirmed_at: string | null;
}

export interface MyApp {
  id: string;
  name: string;
  package_name: string;
  status: "pending_review" | "approved" | "rejected" | "archived";
  icon_path: string | null;
  rejection_reason: string | null;
  tests: { status: string }[];
}

export interface Tester {
  assignment_id: string;
  tester_number: number;
  status: string;
  day_number: number;
  completed_days: number;
  evidence_count: number;
  review_until: string | null;
  can_review: boolean;
  objection_reason: string | null;
  objection_details: string | null;
  objection_reply: string | null;
  decision_reason: string | null;
}

export interface Feedback {
  tester_number: number;
  kind: "intermediate" | "final";
  worked: string;
  failed: string;
  improve: string;
}

export const ICONS = "testbridge-app-icons";

/** Aprobada, pero todavia no abierta a los testers. */
export const isWaiting = (app: MyApp) =>
  app.status === "approved" && app.tests.some((test) => test.status === "pending_payment");

// RLS devuelve unicamente el perfil de quien inicio sesion.
export async function loadProfile(): Promise<Profile> {
  const { data, error } = await supabase.from("profiles").select("id,status,adult_confirmed_at").single();
  if (error) throw error;
  return data;
}

export async function loadApps(owner: string): Promise<{ apps: MyApp[]; urls: Urls }> {
  // RLS tambien muestra apps aprobadas de otros: aca van solo las propias.
  const { data, error } = await supabase
    .from("apps")
    .select("id,name,package_name,status,icon_path,rejection_reason,tests(status)")
    .eq("owner_id", owner)
    .order("created_at", { ascending: false });
  if (error) throw error;
  const apps = data as MyApp[];
  // Sin los iconos la lista igual sirve.
  const urls = await signedUrls(ICONS, apps.map((app) => app.icon_path)).catch(() => ({}));
  return { apps, urls };
}

export async function loadTesters(appId: string): Promise<{ testers: Tester[]; feedback: Feedback[] }> {
  const [testers, feedback] = await Promise.all([
    supabase.rpc("app_testers", { p_app_id: appId }),
    supabase.rpc("app_feedback", { p_app_id: appId }),
  ]);
  if (testers.error) throw testers.error;
  if (feedback.error) throw feedback.error;
  return { testers: testers.data as Tester[], feedback: feedback.data as Feedback[] };
}
