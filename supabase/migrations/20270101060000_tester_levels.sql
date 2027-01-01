-- TestBridge / Etapa C. Niveles de los testers y responsable de cada rechazo.
begin;

-- El nivel se calcula siempre a partir de los resultados: no hay un valor que
-- pueda quedar desactualizado ni que alguien pueda editar.
alter table public.profiles drop column tester_level;

alter table public.admin_decisions add column fault text
    check (fault is null or (fault in ('tester', 'developer', 'platform') and not approved));

-- Resultados que cuentan, del mas viejo al mas nuevo. Un corte por culpa del
-- desarrollador o de TestBridge no aparece; una reserva vencida, tampoco.
create function testbridge_private.tester_results(p_profile uuid)
returns table (seq integer, success boolean)
language sql stable security definer set search_path = ''
as $$
    select (row_number() over (order by coalesce(approved_at, ended_at), id))::integer,
           status = 'approved'
    from public.test_assignments
    where tester_id = p_profile
      and (status = 'approved' or (status in ('rejected', 'abandoned') and end_reason = 'tester'))
$$;

-- 0 nuevo, 1 confiable, 2 experimentado. Recorre los resultados en orden:
-- una prueba aprobada sube al nivel que corresponde si el cumplimiento de las
-- ultimas 20 llega a 90%; un incumplimiento que lo deja por debajo baja un nivel.
create function testbridge_private.tester_level(p_profile uuid)
returns integer language plpgsql stable security definer set search_path = ''
as $$
declare
    v_row record;
    v_level integer := 0;
begin
    for v_row in
        select r.success,
               count(*) filter (where r.success) over (order by r.seq) as completed,
               10 * count(*) filter (where r.success) over recent >= 9 * count(*) over recent as reliable
        from testbridge_private.tester_results(p_profile) r
        window recent as (order by r.seq rows 19 preceding)
        order by r.seq
    loop
        if v_row.success and v_row.reliable then
            v_level := greatest(v_level, case when v_row.completed >= 15 then 2
                                              when v_row.completed >= 5 then 1 else 0 end);
        elsif not v_row.success and not v_row.reliable then
            v_level := greatest(v_level - 1, 0);
        end if;
    end loop;
    return v_level;
end
$$;

create function testbridge_private.level_limit(p_level integer)
returns integer language sql immutable set search_path = ''
as $$ select case p_level when 2 then 20 when 1 then 10 else 5 end $$;

create function testbridge_private.ongoing_tests(p_profile uuid)
returns integer language sql stable security definer set search_path = ''
as $$
    select count(*)::integer from public.test_assignments
    where tester_id = p_profile and (
        (status = 'active' and not testbridge_private.final_deadline_passed(enrolled_at))
        or (status = 'reserved' and reserved_until > now()))
$$;

-- missing: cuantas pruebas aprobadas seguidas faltan para el proximo nivel.
create function testbridge_private.my_level()
returns table (level integer, test_limit integer, ongoing integer, completed integer,
               recent integer, recent_completed integer, missing integer)
language plpgsql stable security definer set search_path = ''
as $$
declare
    v_profile uuid := testbridge_private.current_profile_id();
    v_total integer;
begin
    if v_profile is null then
        return;
    end if;
    level := testbridge_private.tester_level(v_profile);
    test_limit := testbridge_private.level_limit(level);
    ongoing := testbridge_private.ongoing_tests(v_profile);
    select count(*), count(*) filter (where success) into v_total, completed
      from testbridge_private.tester_results(v_profile);
    select count(*), count(*) filter (where success) into recent, recent_completed
      from testbridge_private.tester_results(v_profile) where seq > v_total - 20;
    if level < 2 then
        -- Con 20 aprobadas seguidas siempre alcanza.
        select min(n) into missing from generate_series(1, 20) n
         where completed + n >= case level when 0 then 5 else 15 end
           and 10 * (n + (select count(*) from testbridge_private.tester_results(v_profile)
                          where success and seq > v_total + n - 20))
               >= 9 * least(20, v_total + n);
    end if;
    return next;
end
$$;

create function public.my_level()
returns table (level integer, test_limit integer, ongoing integer, completed integer,
               recent integer, recent_completed integer, missing integer)
language sql stable security invoker set search_path = ''
as $$ select * from testbridge_private.my_level() $$;

-- Igual que antes, con el limite segun el nivel calculado.
create or replace function testbridge_private.take_test(p_test_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_test public.tests%rowtype;
    v_current public.test_assignments%rowtype;
begin
    -- Siempre se bloquea primero el perfil y despues la prueba. Asi los pedidos
    -- simultaneos no superan el cupo del tester ni el de la prueba.
    select id into v_tester from public.profiles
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
    if testbridge_private.ongoing_tests(v_tester)
       >= testbridge_private.level_limit(testbridge_private.tester_level(v_tester)) then
        raise exception 'limit_reached' using errcode = '22023';
    end if;

    insert into public.test_assignments (test_id, developer_id, tester_id)
    values (p_test_id, v_test.owner_id, v_tester)
    on conflict (test_id, tester_id) do update set reserved_until = excluded.reserved_until;
end
$$;

-- Ahora un rechazo indica de quien fue la responsabilidad.
drop function public.admin_decide_test(uuid, boolean, text, boolean);
drop function testbridge_private.admin_decide_test(uuid, boolean, text, boolean);
create function testbridge_private.admin_decide_test(
    p_assignment_id uuid, p_approve boolean, p_reason text, p_reply_seen boolean, p_fault text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_reason text := btrim(coalesce(p_reason, ''));
begin
    if not testbridge_private.is_admin() then
        raise exception 'not_admin' using errcode = '42501';
    end if;
    perform 1 from public.test_assignments where id = p_assignment_id for update;
    if not found or p_approve is null or not testbridge_private.awaits_decision(p_assignment_id) then
        raise exception 'already_decided' using errcode = '22023';
    end if;
    if char_length(v_reason) not between 10 and 1000 then
        raise exception 'reason_required' using errcode = '22023';
    end if;
    if not coalesce(p_reply_seen, false) and exists (
        select 1 from public.objections where assignment_id = p_assignment_id and reply is not null) then
        raise exception 'reply_arrived' using errcode = '22023';
    end if;
    if p_approve and not testbridge_private.can_be_approved(p_assignment_id) then
        raise exception 'requirements_missing' using errcode = '22023';
    end if;
    if not p_approve and (p_fault is null or p_fault not in ('tester', 'developer', 'platform')) then
        raise exception 'fault_required' using errcode = '22023';
    end if;
    update public.test_assignments
       set status = case when p_approve then 'approved' else 'rejected' end,
           approved_at = case when p_approve then now() end,
           ended_at = case when p_approve then ended_at else now() end,
           end_reason = case when p_approve then end_reason else p_fault end,
           objection_resolved_at = now(),
           decision_reason = v_reason
     where id = p_assignment_id;
    insert into public.admin_decisions (admin_id, assignment_id, approved, reason, fault)
    values (testbridge_private.current_profile_id(), p_assignment_id, p_approve, v_reason,
            case when not p_approve then p_fault end);
end
$$;

create function public.admin_decide_test(
    p_assignment_id uuid, p_approve boolean, p_reason text, p_reply_seen boolean,
    p_fault text default null
)
returns void language sql security invoker set search_path = ''
as $$
    select testbridge_private.admin_decide_test(p_assignment_id, p_approve, p_reason, p_reply_seen, p_fault)
$$;

revoke all on function testbridge_private.tester_results(uuid), testbridge_private.tester_level(uuid),
    testbridge_private.level_limit(integer), testbridge_private.ongoing_tests(uuid),
    testbridge_private.my_level(), public.my_level(),
    testbridge_private.admin_decide_test(uuid, boolean, text, boolean, text),
    public.admin_decide_test(uuid, boolean, text, boolean, text)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.my_level(), public.my_level(),
    testbridge_private.admin_decide_test(uuid, boolean, text, boolean, text),
    public.admin_decide_test(uuid, boolean, text, boolean, text)
    to authenticated;

commit;
