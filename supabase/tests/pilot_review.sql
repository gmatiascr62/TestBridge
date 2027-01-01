-- SOLO PILOTO. Termina la prueba de Ajustes con datos ficticios para probar la
-- revision del desarrollador. No acreditar recompensas: eliminar antes del lanzamiento.
-- Despues de BEGIN agregar SET LOCAL testbridge.pilot_settings_assignment con el UUID verificado.
begin;
do $$
declare
    v_id uuid := nullif(current_setting('testbridge.pilot_settings_assignment', true), '')::uuid;
    v_row public.test_assignments%rowtype;
begin
    if v_id is null then raise exception 'pilot_assignment_id_required'; end if;
    perform 1 from public.profiles p join public.test_assignments ta on ta.tester_id = p.id
     where ta.id = v_id for update of p;
    select ta.* into strict v_row from public.test_assignments ta
      join public.tests t on t.id = ta.test_id join public.apps a on a.id = t.app_id
     where ta.id = v_id and a.package_name = 'com.android.settings' and ta.status = 'active'
       and a.status = 'approved' and t.status = 'running'
       and ta.enrolled_on = (now() at time zone 'UTC')::date - 6
     for update of ta;
    -- Exige el intermedio que Matias envio desde el celular.
    if (select array_agg(kind) from public.feedback where assignment_id = v_id)
       is distinct from array['intermediate']
       or v_row.submitted_at is not null or v_row.developer_accepted_at is not null
       or v_row.objected_at is not null
       or exists (select 1 from public.balance_movements where assignment_id = v_id) then
        raise exception 'pilot_not_ready';
    end if;
    delete from public.test_sessions where assignment_id = v_id;
    delete from public.evidence_requests where assignment_id = v_id;
    delete from public.check_ins where assignment_id = v_id;
    update public.test_assignments set enrolled_at = now() - interval '337 hours' where id = v_id;
    -- Las dos rutas son ficticias: no hay archivos y no habilitan recompensas reales.
    insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds,
                                 screenshot_path, evidence_kind, status, validated_at)
    select id, enrolled_on, enrolled_on + n, 60,
           case when n in (1, 2) then id::text || '/piloto-' || n || '.jpg' end,
           case when n in (1, 2) then 'screenshot' end, 'accepted', now()
    from public.test_assignments cross join generate_series(0, 11) n where id = v_id;
    insert into public.feedback(assignment_id, kind, worked, failed, improve)
    values (v_id, 'final', 'Dato ficticio del piloto', 'Nada', 'Nada');
    update public.test_assignments set status = 'submitted', submitted_at = now() where id = v_id;
end $$;
commit;
