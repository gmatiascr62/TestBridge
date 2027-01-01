# TestBridge — Supabase / Etapa A

Etapa B: `confirm_adult.sql` agrega la confirmación de edad; `submit_app.sql`, la
publicación de apps con su ícono; `take_tests.sql`, la elección
de pruebas; `daily_activity.sql`, la actividad diaria; y
`surprise_evidence.sql`, las capturas en días sorpresa; y `feedback.sql`, los dos
feedbacks y el cierre de la prueba.

La migración inicial crea ocho tablas: `profiles` (una cuenta, ambos roles),
`apps`, `tests`, `test_links`, `test_assignments`, `check_ins`, `feedback`
y `balance_movements`.

- El catálogo no contiene el enlace de la prueba; lo consultan el dueño y los
  testers que la tomaron y que siguen en la prueba. Solo admite URLs HTTPS
  de `play.google.com` y los identificadores de Android deben tener un formato válido.
- RLS en las ocho tablas. Los usuarios autenticados tienen acceso de lectura
  acotado y ningún permiso directo de escritura. El servidor realiza las
  escrituras tras verificar identidad y autorización en cada operación.
- Las capturas van al bucket privado `testbridge-screenshots`. El tester solo puede
  subir una el día que se le pide y ver las suyas; el desarrollador no las ve.
- `review_test()` permite al desarrollador aceptar u objetar durante 72 horas y
  `reply_objection()`, al tester, responder una vez. `app_testers()` muestra el avance
  sin identificar a los testers. `close_assignments()` corre cada hora con `pg_cron`:
  aprueba lo no objetado y cierra lo vencido. Lo marcado con `needs_review` o
  `objected_at` lo decide una persona. Nada de esto acredita saldo.
- Panel web (`web/`): `admin_apps()` y `admin_cases()` listan lo pendiente;
  `admin_decide_app()` y `admin_decide_test()` guardan la decisión y la registran en
  `admin_decisions`. Solo funcionan para los perfiles de `testbridge_private.admins`,
  que se cargan a mano.
- Pagos (solo testnet): `create_order()` da un monto único; la función
  `functions/verify-payment` lee la transacción en la red y `confirm_payment()`, solo para
  el servidor, registra el pago y abre la prueba. La configuración está en
  `testbridge_private.payment_settings`, que se carga a mano. Nunca se guardan claves
  de una billetera. Pruebas: `node --test supabase/functions/verify-payment/verify.test.ts`.
- `submit_feedback()` recibe el intermedio (días 7 a 14) y el final (hasta 3 días
  después de completar 14 días). El final exige los requisitos y pasa la prueba a
  `submitted`; no acredita pagos. `app_feedback()` se lo muestra al desarrollador
  sin identificar al tester. `tests/pilot_feedback.sql` es solo para el piloto.
- Al empezar, el servidor elige dos días sorpresa (`evidence_requests`, sin acceso
  para clientes) y reemplaza los que vencen. `submit_evidence()` recibe la captura o,
  si la app las bloquea, la alternativa con texto; si el desarrollador no lo había
  avisado, queda con `needs_review`.
- `list_open_tests()` y `my_tests()` muestran las pruebas disponibles y las propias.
  `take_test()` reserva un lugar por 24 horas, respetando los 15 lugares y el
  límite por nivel (5/10/20). El nivel no se guarda: `tester_level()` lo calcula con los
  resultados, y `my_level()` se lo muestra al tester. `start_test()` inicia los 14 días. La app controla que
  la app a probar esté instalada, pero el servidor no puede verificarlo.
- `start_session()` y `finish_session()` registran la actividad diaria con el
  reloj del servidor: al menos 60 segundos, un registro por día UTC y una sola
  sesión abierta por tester. Miden el tiempo fuera de TestBridge, no el uso real.
- `submit_app()` publica una app propia: crea la app en revisión, su prueba
  pendiente de pago y el enlace, todo en una transacción. Antes, el cliente
  sube el ícono a su carpeta del bucket privado `testbridge-app-icons`.
- `confirm_adult()` registra la
  fecha en que el propio usuario declara ser mayor de 18. No recibe datos y
  conserva la primera fecha. Es una declaración, no una verificación.
- El saldo se calcula sumando `amount_usdt` del libro mayor del usuario.
  No existe una columna de saldo editable. La recompensa es exactamente
  1 USDT (numeric), una sola vez por asignación aprobada. El libro mayor
  rechaza ediciones, borrados y truncado.
- Para el prototipo se cuentan los días de actividad en UTC y los 14 días
  desde la inscripción individual. Confirmar el criterio en el piloto.

## Probar en local

Con Supabase CLI y Docker instalados, inicializar la configuración local
(`supabase init`, si aún no existe), iniciar Supabase y aplicar las migraciones
(`supabase start`, `supabase db reset` **solo en local**).
Con la URL de PostgreSQL local que muestra `supabase status`, ejecutar:

```sh
psql "$LOCAL_DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/security_smoke.sql
```

Las pruebas usan datos ficticios y un rollback. Verifican RLS, aislamiento
de enlaces, feedback, capturas y saldos, autoasignación, recompensa sin
evidencia, duplicación e inmutabilidad del libro mayor, así como formatos de
identificadores y enlaces de Google Play.

## Pendiente de las etapas siguientes

- Endpoints de servidor con transacciones para asignaciones, cupos 5/10/20,
  niveles y reputación, estados y sustituciones. El servidor debe bloquear
  filas apropiadas para evitar exceder cupos en peticiones simultáneas.
- Verificar inscripción real y continuidad, sesión, solicitudes de captura,
  objeciones, validaciones administrativas y cierre de pruebas. Los mínimos
  estructurales del roadmap no sustituyen la verificación humana.
- Pagos, reservas, retiros y reversos del libro mayor se agregan en Etapa D
  (testnet). No hay integración de dinero real. Tampoco hay claves en el repo.
- Implementar eliminación de cuenta, retención/anónimización de datos y
  resolución de saldo pendiente antes de producción.

No guardar criterios internos de fraude en el repositorio. No usar credenciales
de servidor en Android o en el navegador.
