"use client";

import type { Session } from "@supabase/supabase-js";
import { Fragment, useEffect, useState, type ReactNode } from "react";
import { supabase } from "../lib/supabase";

interface Props {
  title: string;
  /** Pagina a la que vuelve Google. Debe estar en las Redirect URLs de Supabase. */
  path: string;
  intro: string;
  children: (email?: string) => ReactNode;
}

export function SignedIn({ title, path, intro, children }: Props) {
  // undefined mientras se averigua si hay una sesion guardada.
  const [session, setSession] = useState<Session | null>();

  useEffect(() => {
    const { data } = supabase.auth.onAuthStateChange((_event, next) => setSession(next));
    return () => data.subscription.unsubscribe();
  }, []);

  return (
    <>
      <header>
        <h1>{title}</h1>
        {session && <button onClick={() => supabase.auth.signOut({ scope: "local" })}>Salir</button>}
      </header>
      {session === undefined && <p>Cargando…</p>}
      {session === null && <SignIn path={path} intro={intro} />}
      {/* La clave descarta los datos y los pedidos en curso al cambiar de cuenta. */}
      {session && <Fragment key={session.user.id}>{children(session.user.email)}</Fragment>}
    </>
  );
}

function SignIn({ path, intro }: { path: string; intro: string }) {
  const [failed, setFailed] = useState(false);

  async function signIn() {
    setFailed(false);
    const { error } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: window.location.origin + path,
        queryParams: { prompt: "select_account" },
      },
    });
    if (error) setFailed(true);
  }

  return (
    <>
      <p>{intro}</p>
      <button className="primary" onClick={signIn}>Entrar con Google</button>
      {failed && <p className="error" role="alert">No pudimos conectarnos. Revisá tu conexión y probá de nuevo.</p>}
    </>
  );
}
