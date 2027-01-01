import { createClient } from "@supabase/supabase-js";

// Datos publicos, los mismos que usa la app. Los permisos los controla la base.
export const supabase = createClient(
  "https://ebpjwcibjfrqufeuihtp.supabase.co",
  "sb_publishable_ks7yyzTsAjlPvARZyBW86g_S6TygZGh",
  { auth: { flowType: "pkce" } },
);
