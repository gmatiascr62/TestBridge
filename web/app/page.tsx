import Link from "next/link";

export default function Home() {
  return (
    <>
      <h1>TestBridge</h1>
      <p>Testers reales para tu app Android. Estamos en construcción.</p>
      <p><Link href="/pagos/">Pagar mi prueba</Link></p>
    </>
  );
}
