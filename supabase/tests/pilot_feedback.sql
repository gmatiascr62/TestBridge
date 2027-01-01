-- SOLO PILOTO. Corre las fechas de dos pruebas de Matias para probar el feedback sin
-- esperar 14 dias. Reemplaza sus registros de actividad por datos ficticios.
-- No usar con testers reales ni despues del piloto. Las dos asignaciones deben
-- eliminarse antes de activar recompensas reales; no acreditar pagos por ellas.
-- Agregar SET LOCAL testbridge.pilot_settings_assignment y testbridge.pilot_youtube_assignment
-- con los UUID verificados de las dos asignaciones, despues de BEGIN y antes del DO.
begin;
do $$
declare
    v_ajustes uuid := nullif(current_setting('testbridge.pilot_settings_assignment', true), '')::uuid;
    v_youtube uuid := nullif(current_setting('testbridge.pilot_youtube_assignment', true), '')::uuid;
    v_ajustes_row public.test_assignments%rowtype;
    v_youtube_row public.test_assignments%rowtype;
    v_shot text;
begin
    -- Indicar explicitamente los dos IDs del piloto en esta transaccion.
    -- La condicion de antiguedad impide reutilizar este script despues de correr las fechas.
    if v_ajustes is null or v_youtube is null or v_ajustes = v_youtube then
        raise exception 'pilot_assignment_ids_required';
    end if;
    -- Serializar contra las operaciones de la app que bloquean primero el perfil.
    perform 1 from public.profiles p join public.test_assignments ta on ta.tester_id = p.id
     where ta.id = v_ajustes for update of p;
    if not found then raise exception 'pilot_tester_missing'; end if;
    select ta.* into strict v_ajustes_row from public.test_assignments ta
      join public.tests t on t.id = ta.test_id join public.apps a on a.id = t.app_id
     where ta.id = v_ajustes and a.package_name = 'com.android.settings'
       and ta.status = 'active' and t.status = 'running' and a.status = 'approved'
       and ta.enrolled_at between now() - interval '48 hours' and now()
     for update of ta;
    select ta.* into strict v_youtube_row from public.test_assignments ta
      join public.tests t on t.id = ta.test_id join public.apps a on a.id = t.app_id
     where ta.id = v_youtube and a.package_name = 'com.google.android.youtube'
       and ta.status = 'active' and t.status = 'running' and a.status = 'approved'
       and ta.enrolled_at between now() - interval '48 hours' and now()
     for update of ta;
    if v_ajustes_row.tester_id <> v_youtube_row.tester_id
       or v_ajustes_row.developer_id <> v_youtube_row.developer_id
       or exists (select 1 from public.feedback where assignment_id in (v_ajustes, v_youtube))
       or exists (select 1 from public.balance_movements where assignment_id in (v_ajustes, v_youtube)) then
        raise exception 'pilot_not_safe';
    end if;
    select c.screenshot_path into v_shot from public.check_ins c
     join storage.objects o on o.bucket_id = 'testbridge-screenshots' and o.name = c.screenshot_path
     where c.assignment_id = v_youtube and c.status = 'accepted'
     order by c.activity_date limit 1;
    if v_shot is null then raise exception 'pilot_youtube_screenshot_missing'; end if;

    delete from public.test_sessions where assignment_id in (v_ajustes, v_youtube);
    delete from public.evidence_requests where assignment_id in (v_ajustes, v_youtube);
    delete from public.check_ins where assignment_id in (v_ajustes, v_youtube);

    -- Ajustes: dia 7, con el dia de hoy sin registrar. Se prueba el intermedio.
    update public.test_assignments set enrolled_at = now() - interval '6 days' where id = v_ajustes;
    insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds, status, validated_at)
    select id, enrolled_on, enrolled_on + n, 60, 'accepted', now()
    from public.test_assignments cross join generate_series(0, 5) n where id = v_ajustes;
    perform testbridge_private.ensure_evidence_days(v_ajustes);

    -- YouTube: 14 dias terminados y requisitos completos. Se prueba el final.
    -- La segunda ruta es deliberadamente ficticia (sin archivo): nunca usar para acreditar recompensas.
    update public.test_assignments set enrolled_at = now() - interval '337 hours' where id = v_youtube;
    insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds,
                                 screenshot_path, evidence_kind, status, validated_at)
    select id, enrolled_on, enrolled_on + n, 60,
           case n when 1 then v_shot
                  when 2 then id::text || '/piloto-2.jpg' end,
           case when n in (1, 2) then 'screenshot' end, 'accepted', now()
    from public.test_assignments cross join generate_series(0, 11) n where id = v_youtube;
    insert into public.feedback(assignment_id, kind, worked, failed, improve)
    values (v_youtube, 'intermediate', 'Dato ficticio del piloto', 'Nada', 'Nada');
end $$;
commit;
