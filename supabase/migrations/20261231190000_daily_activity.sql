-- TestBridge / Etapa B. Actividad diaria: "Probar ahora" y registro al volver.
-- Mide el tiempo fuera de TestBridge con el reloj del servidor. Es evidencia
-- parcial: no demuestra que se haya usado la app.
begin;

-- Una sola sesion abierta por tester: el mismo minuto no sirve para dos pruebas.
create table public.test_sessions (
    tester_id uuid primary key references public.profiles(id),
    assignment_id uuid not null,
    started_at timestamptz not null default now(),
    foreign key (assignment_id, tester_id) references public.test_assignments(id, tester_id)
);
create index test_sessions_assignment_idx on public.test_sessions(assignment_id);
alter table public.test_sessions enable row level security;
revoke all on table public.test_sessions from public, anon, authenticated, service_role;
grant select, delete on table public.test_sessions to service_role;

create function testbridge_private.start_session(p_test_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_assignment public.test_assignments%rowtype;
    v_today date := (now() at time zone 'UTC')::date;
begin
    select id into v_tester from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select ta.* into v_assignment
      from public.test_assignments ta join public.tests t on t.id = ta.test_id
     where ta.test_id = p_test_id and ta.tester_id = v_tester and ta.status = 'active'
       and t.status = 'running' and testbridge_private.is_approved_app(t.app_id);
    if not found then
        raise exception 'test_unavailable' using errcode = '22023';
    end if;
    if v_today >= v_assignment.enrolled_on + 14 then
        raise exception 'test_over' using errcode = '22023';
    end if;
    if exists (select 1 from public.check_ins
               where assignment_id = v_assignment.id and activity_date = v_today) then
        raise exception 'already_today' using errcode = '22023';
    end if;
    insert into public.test_sessions (tester_id, assignment_id) values (v_tester, v_assignment.id)
    on conflict (tester_id) do update
        set assignment_id = excluded.assignment_id, started_at = excluded.started_at;
end
$$;

-- Devuelve: recorded, already, short, expired o none (no habia sesion abierta).
create function testbridge_private.finish_session()
returns text language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_session public.test_sessions%rowtype;
    v_assignment public.test_assignments%rowtype;
    v_seconds integer;
begin
    select id into v_tester from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    delete from public.test_sessions where tester_id = v_tester returning * into v_session;
    if not found then
        return 'none';
    end if;
    select ta.* into v_assignment
      from public.test_assignments ta join public.tests t on t.id = ta.test_id
     where ta.id = v_session.assignment_id and ta.status = 'active' and t.status = 'running'
       and testbridge_private.is_approved_app(t.app_id);
    if not found then
        return 'none';
    end if;
    -- Una sesion anterior a una nueva fecha de inscripcion no puede contar.
    if (v_session.started_at at time zone 'UTC')::date < v_assignment.enrolled_on
       or (v_session.started_at at time zone 'UTC')::date >= v_assignment.enrolled_on + 14 then
        return 'expired';
    end if;
    -- Quien no vuelve enseguida a TestBridge no pierde el dia, con un limite.
    if v_session.started_at < now() - interval '24 hours' then
        return 'expired';
    end if;
    v_seconds := floor(extract(epoch from now() - v_session.started_at));
    if v_seconds < 60 then
        return 'short';
    end if;
    -- Cuenta para el dia en que empezo, aunque se vuelva despues de la medianoche UTC.
    insert into public.check_ins (assignment_id, enrolled_on, activity_date,
                                  session_seconds, status, validated_at)
    values (v_assignment.id, v_assignment.enrolled_on,
            (v_session.started_at at time zone 'UTC')::date, v_seconds, 'accepted', now())
    on conflict (assignment_id, activity_date) do nothing;
    if not found then
        return 'already';
    end if;
    return 'recorded';
end
$$;

revoke all on function testbridge_private.start_session(uuid), testbridge_private.finish_session()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.start_session(uuid),
    testbridge_private.finish_session() to authenticated;

create function public.start_session(p_test_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.start_session(p_test_id) $$;

create function public.finish_session()
returns text language sql security invoker set search_path = ''
as $$ select testbridge_private.finish_session() $$;

-- Se agregan columnas al resultado; las versiones anteriores de la app siguen andando.
drop function public.my_tests();
create function public.my_tests()
returns table (test_id uuid, name text, package_name text, description text, icon_path text,
               status text, reserved_until timestamptz, day_number integer, opt_in_url text,
               completed_days integer, done_today boolean, is_over boolean, next_day_at timestamptz)
language sql stable security invoker set search_path = ''
as $$
    select t.id, a.name, a.package_name, a.description, a.icon_path,
           ta.status, ta.reserved_until,
           -- least() ignora los nulos: sin el case, una reserva seria "dia 14".
           case when ta.enrolled_on is not null then
               least(t.duration_days, d.today - ta.enrolled_on + 1)
           end,
           l.opt_in_url,
           (select count(*)::integer from public.check_ins c
             where c.assignment_id = ta.id and c.status = 'accepted'),
           exists (select 1 from public.check_ins c
                    where c.assignment_id = ta.id and c.activity_date = d.today),
           coalesce(d.today >= ta.enrolled_on + t.duration_days, false),
           (d.today + 1)::timestamp at time zone 'UTC'
    from public.test_assignments ta
    cross join (select (now() at time zone 'UTC')::date as today) d
    join public.tests t on t.id = ta.test_id
    join public.apps a on a.id = t.app_id
    left join public.test_links l on l.test_id = t.id
    where ta.tester_id = testbridge_private.current_profile_id()
      and (ta.status in ('active', 'submitted', 'approved', 'rejected')
           or (ta.status = 'reserved' and ta.reserved_until > now()))
    order by ta.created_at desc
$$;

revoke all on function public.start_session(uuid), public.finish_session(), public.my_tests()
    from public, anon, authenticated, service_role;
grant execute on function public.start_session(uuid), public.finish_session(), public.my_tests()
    to authenticated;

commit;
