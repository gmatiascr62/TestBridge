-- TestBridge / Etapa B. El tester elige una prueba, reserva un lugar y la empieza.
-- Reserva: 24 horas para inscribirse en Google Play e instalar la app.
begin;

-- Una reserva vencida no ocupa lugar ni cuenta en contra. No hace falta una
-- tarea programada: el vencimiento se evalua en cada consulta.
alter table public.test_assignments
    add column reserved_until timestamptz not null default now() + interval '24 hours';

-- Con la reserva vencida se deja de ver el enlace.
alter policy test_links_read_participants on public.test_links
    using (
        exists (
            select 1 from public.tests t
            where t.id = test_links.test_id and t.owner_id = (select testbridge_private.current_profile_id())
        )
        or ((select testbridge_private.can_participate()) and exists (
            select 1 from public.test_assignments ta
            join public.tests t on t.id = ta.test_id
            where t.status in ('recruiting', 'running') and ta.test_id = test_links.test_id
              and testbridge_private.is_approved_app(t.app_id)
              and ta.tester_id = (select testbridge_private.current_profile_id())
              and (ta.status in ('active', 'submitted')
                   or (ta.status = 'reserved' and ta.reserved_until > now()))
        ))
    );

-- Lugares ocupados. Los abandonos, rechazos y cancelaciones liberan el lugar.
create function testbridge_private.taken_places(target uuid)
returns integer language sql stable security definer set search_path = ''
as $$
    select count(*)::integer from public.test_assignments
    where test_id = target and (
        status in ('active', 'submitted', 'approved')
        or (status = 'reserved' and reserved_until > now())
    )
$$;
revoke all on function testbridge_private.taken_places(uuid)
    from public, anon, authenticated, service_role;

create function testbridge_private.list_open_tests()
returns table (test_id uuid, name text, package_name text, description text,
               icon_path text, free_places integer)
language sql stable security definer set search_path = ''
as $$
    select t.id, a.name, a.package_name, a.description, a.icon_path,
           t.target_testers - p.taken
    from public.tests t
    join public.apps a on a.id = t.app_id
    cross join lateral (select testbridge_private.taken_places(t.id) as taken) p
    where testbridge_private.can_participate()
      and t.status in ('recruiting', 'running') and a.status = 'approved'
      and t.owner_id <> testbridge_private.current_profile_id()
      and p.taken < t.target_testers
      and not exists (
          select 1 from public.test_assignments ta
          where ta.test_id = t.id and ta.tester_id = testbridge_private.current_profile_id()
            and not (ta.status = 'reserved' and ta.reserved_until <= now())
      )
    order by t.created_at
    limit 100
$$;

create function testbridge_private.take_test(p_test_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_level text;
    v_test public.tests%rowtype;
    v_current public.test_assignments%rowtype;
begin
    -- Siempre se bloquea primero el perfil y despues la prueba. Asi los pedidos
    -- simultaneos no superan el cupo del tester ni el de la prueba.
    select id, tester_level into v_tester, v_level from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select * into v_test from public.tests where id = p_test_id for update;
    if not found or v_test.owner_id = v_tester
       or v_test.status not in ('recruiting', 'running')
       or not testbridge_private.is_approved_app(v_test.app_id) then
        raise exception 'test_unavailable' using errcode = '22023';
    end if;

    select * into v_current from public.test_assignments
     where test_id = p_test_id and tester_id = v_tester;
    if found then
        if v_current.status <> 'reserved' then
            raise exception 'already_taken' using errcode = '22023';
        end if;
        if v_current.reserved_until > now() then
            return;
        end if;
    end if;

    if testbridge_private.taken_places(p_test_id) >= v_test.target_testers then
        raise exception 'test_full' using errcode = '22023';
    end if;
    if (select count(*) from public.test_assignments
        where tester_id = v_tester and (status = 'active'
              or (status = 'reserved' and reserved_until > now())))
       >= (case v_level when 'experienced' then 20 when 'trusted' then 10 else 5 end) then
        raise exception 'limit_reached' using errcode = '22023';
    end if;

    insert into public.test_assignments (test_id, developer_id, tester_id)
    values (p_test_id, v_test.owner_id, v_tester)
    on conflict (test_id, tester_id) do update set reserved_until = excluded.reserved_until;
end
$$;

create function testbridge_private.start_test(p_test_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_test public.tests%rowtype;
    v_current public.test_assignments%rowtype;
begin
    select id into v_tester from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select * into v_test from public.tests where id = p_test_id for update;
    if not found or v_test.status not in ('recruiting', 'running')
       or not testbridge_private.is_approved_app(v_test.app_id) then
        raise exception 'test_unavailable' using errcode = '22023';
    end if;
    select * into v_current from public.test_assignments
     where test_id = p_test_id and tester_id = v_tester;
    if not found then
        raise exception 'test_unavailable' using errcode = '22023';
    end if;
    -- Repetir el pedido no reinicia los 14 dias.
    if v_current.status = 'active' then
        return;
    end if;
    if v_current.status <> 'reserved' then
        raise exception 'test_unavailable' using errcode = '22023';
    end if;
    if v_current.reserved_until <= now() then
        raise exception 'reservation_expired' using errcode = '22023';
    end if;
    update public.test_assignments set status = 'active', enrolled_at = now()
     where id = v_current.id;
    update public.tests set status = 'running' where id = p_test_id and status = 'recruiting';
end
$$;

revoke all on function testbridge_private.list_open_tests(),
    testbridge_private.take_test(uuid), testbridge_private.start_test(uuid)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.list_open_tests(),
    testbridge_private.take_test(uuid), testbridge_private.start_test(uuid) to authenticated;

-- Puntos de entrada de la API.
create function public.list_open_tests()
returns table (test_id uuid, name text, package_name text, description text,
               icon_path text, free_places integer)
language sql stable security invoker set search_path = ''
as $$ select * from testbridge_private.list_open_tests() $$;

create function public.take_test(p_test_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.take_test(p_test_id) $$;

create function public.start_test(p_test_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.start_test(p_test_id) $$;

-- Pruebas propias del tester. RLS se aplica con sus permisos.
create function public.my_tests()
returns table (test_id uuid, name text, package_name text, description text, icon_path text,
               status text, reserved_until timestamptz, day_number integer, opt_in_url text)
language sql stable security invoker set search_path = ''
as $$
    select t.id, a.name, a.package_name, a.description, a.icon_path,
           ta.status, ta.reserved_until,
           -- least() ignora los nulos: sin el case, una reserva seria "dia 14".
           case when ta.enrolled_on is not null then
               least(t.duration_days, (now() at time zone 'UTC')::date - ta.enrolled_on + 1)
           end,
           l.opt_in_url
    from public.test_assignments ta
    join public.tests t on t.id = ta.test_id
    join public.apps a on a.id = t.app_id
    left join public.test_links l on l.test_id = t.id
    where ta.tester_id = testbridge_private.current_profile_id()
      and (ta.status in ('active', 'submitted', 'approved', 'rejected')
           or (ta.status = 'reserved' and ta.reserved_until > now()))
    order by ta.created_at desc
$$;

revoke all on function public.list_open_tests(), public.take_test(uuid),
    public.start_test(uuid), public.my_tests() from public, anon, authenticated, service_role;
grant execute on function public.list_open_tests(), public.take_test(uuid),
    public.start_test(uuid), public.my_tests() to authenticated;

commit;
