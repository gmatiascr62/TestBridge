-- SOLO PILOTO. Corre las fechas de dos pruebas de Matias para probar el feedback sin
-- esperar 14 dias. Reemplaza sus registros de actividad por datos ficticios.
-- No usar con testers reales ni despues del piloto.
begin;
do $$
declare
    v_ajustes uuid;
    v_youtube uuid;
    v_shot text;
begin
    select ta.id into strict v_ajustes from public.test_assignments ta
      join public.tests t on t.id = ta.test_id join public.apps a on a.id = t.app_id
     where a.package_name = 'com.android.settings' and ta.status = 'active';
    select ta.id into strict v_youtube from public.test_assignments ta
      join public.tests t on t.id = ta.test_id join public.apps a on a.id = t.app_id
     where a.package_name = 'com.google.android.youtube' and ta.status = 'active';
    select screenshot_path into v_shot from public.check_ins
     where assignment_id = v_youtube and screenshot_path is not null order by activity_date limit 1;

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
    update public.test_assignments set enrolled_at = now() - interval '337 hours' where id = v_youtube;
    insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds,
                                 screenshot_path, evidence_kind, status, validated_at)
    select id, enrolled_on, enrolled_on + n, 60,
           case n when 1 then coalesce(v_shot, id::text || '/piloto-1.jpg')
                  when 2 then id::text || '/piloto-2.jpg' end,
           case when n in (1, 2) then 'screenshot' end, 'accepted', now()
    from public.test_assignments cross join generate_series(0, 11) n where id = v_youtube;
    insert into public.feedback(assignment_id, kind, worked, failed, improve)
    values (v_youtube, 'intermediate', 'Dato ficticio del piloto', 'Nada', 'Nada');
end $$;
commit;
