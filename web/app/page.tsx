import Link from "next/link";

export default function Home() {
  return (
    <>
      <h1>TestBridge</h1>
      <p className="lead">15 personas reales prueban tu app Android durante 14 días y te dejan sus comentarios.</p>
      <p className="warning">
        Estamos preparando la primera ronda. Todavía no cobramos, y las recompensas a los testers no están activas.
      </p>

      <section>
        <h2>Quiero probar mi app</h2>
        <p>Google les pide a las cuentas personales nuevas 12 testers durante 14 días seguidos antes de publicar. Con TestBridge:</p>
        <ol>
          <li>Publicás tu app acá, en la web.</li>
          <li>La revisamos y la abrimos a 15 testers.</li>
          <li>Ves su avance y leés sus comentarios.</li>
        </ol>
        <p>Precio previsto: 16 USDT por prueba.</p>
        <p><Link className="button primary" href="/desarrollador/">Publicar mi app</Link></p>
      </section>

      <section>
        <h2>Quiero ser tester</h2>
        <p>Probás apps desde tu celular Android y cuando termines la prueba, si cumpliste, ganás una recompensa. Tenés que:</p>
        <ul>
          <li>Ser mayor de 18 años.</li>
          <li>Usar cada app al menos 1 minuto por día, 12 de los 14 días.</li>
          <li>Mandar 2 capturas en días sorpresa y 2 comentarios sinceros.</li>
        </ul>
        <p>Recompensa prevista: 1 USDT por prueba aprobada, aunque Google después rechace la app.</p>
        <p><span className="button" aria-disabled="true">Descargar la app: próximamente</span></p>
      </section>

      <section>
        <h2>Lo que tenés que saber</h2>
        <ul>
          <li>Los testers reciben un pago por su trabajo. No se pagan ni se piden reseñas.</li>
          <li>TestBridge es independiente de Google. La decisión sobre tu app y tu cuenta es de Google, y no existe una autorización oficial para este tipo de servicio.</li>
          <li>Respondemos por los testers, no garantizamos que Google apruebe tu app.</li>
        </ul>
      </section>
    </>
  );
}
