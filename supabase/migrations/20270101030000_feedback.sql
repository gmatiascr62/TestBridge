-- TestBridge / Etapa B. Feedback intermedio y final, y cierre de la prueba del tester.
begin;

-- Tres respuestas en lugar de un texto unico. La tabla todavia no tiene datos:
-- si los tuviera, las columnas obligatorias harian fallar esta migracion.
alter table public.feedback
    add column worked text not null check (char_length(btrim(worked)) between 1 and 1500),
    add column failed text not null check (char_length(btrim(failed)) between 1 and 1500),
    add column improve text not null check (char_length(btrim(improve)) between 1 and 1500),
    drop column body;

-- 14 dias mas 3 de plazo para el feedback final.
create function testbridge_private.final_deadline_passed(p_enrolled_at timestamptz)
returns boolean language sql stable set search_path = ''
as $$ select now() >= p_enrolled_at + interval '408 hours' $$;

-- Lo necesario antes del feedback final: 12 dias, 2 capturas y el intermedio.
create function testbridge_private.requirements_met(p_assignment uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.test_assignments
                   where id = p_assignment and tester_id = testbridge_private.current_profile_id())
       and (select count(*) >= 12 and count(*) filter (where screenshot_path is not null) >= 2
              from public.check_ins where assignment_id = p_assignment and status = 'accepted')
       and exists (select 1 from public.feedback
                   where assignment_id = p_assignment and kind = 'intermediate')
$$;

create function testbridge_private.submit_feedback(
    p_test_id uuid, p_kind text, p_worked text, p_failed text, p_improve text
)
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
       and t.status = 'running' and testbridge_private.is_approved_app(t.app_id)
     for update of ta;
    if not found or p_kind is null or p_kind not in ('intermediate', 'final')
       or exists (select 1 from public.feedback
                  where assignment_id = v_assignment.id and kind = p_kind) then
        raise exception 'feedback_closed' using errcode = '22023';
    end if;
    if p_kind = 'intermediate'
       and v_today not between v_assignment.enrolled_on + 6 and v_assignment.enrolled_on + 13 then
        raise exception 'feedback_closed' using errcode = '22023';
    end if;
    if p_kind = 'final' then
        if now() < v_assignment.enrolled_at + interval '336 hours'
           or testbridge_private.final_deadline_passed(v_assignment.enrolled_at) then
            raise exception 'feedback_closed' using errcode = '22023';
        end if;
        if not testbridge_private.requirements_met(v_assignment.id) then
            raise exception 'requirements_missing' using errcode = '22023';
        end if;
    end if;
    -- "Nada" es una respuesta valida, pero no las tres.
    if least(char_length(btrim(coalesce(p_worked, ''))), char_length(btrim(coalesce(p_failed, ''))),
             char_length(btrim(coalesce(p_improve, '')))) < 1
       or greatest(char_length(btrim(p_worked)), char_length(btrim(p_failed)),
                   char_length(btrim(p_improve))) > 1500
       or char_length(btrim(p_worked)) + char_length(btrim(p_failed))
          + char_length(btrim(p_improve)) < 60 then
        raise exception 'feedback_short' using errcode = '22023';
    end if;
    insert into public.feedback (assignment_id, kind, worked, failed, improve)
    values (v_assignment.id, p_kind, btrim(p_worked), btrim(p_failed), btrim(p_improve));
    if p_kind = 'final' then
        -- Empiezan los 3 dias del desarrollador para objetar. No acredita ningun pago.
        update public.test_assignments set status = 'submitted', submitted_at = now()
         where id = v_assignment.id;
    end if;
end
$$;

-- Vencido el plazo del feedback final, el lugar se libera para un reemplazo y la
-- prueba deja de contar en el limite del tester.
create or replace function testbridge_private.taken_places(target uuid)
returns integer language sql stable security definer set search_path = ''
as $$
    select count(*)::integer from public.test_assignments
    where test_id = target and (
        status in ('submitted', 'approved')
        or (status = 'active' and not testbridge_private.final_deadline_passed(enrolled_at))
        or (status = 'reserved' and reserved_until > now())
    )
$$;

create or replace function testbridge_private.take_test(p_test_id uuid)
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
        where tester_id = v_tester and (
              (status = 'active' and not testbridge_private.final_deadline_passed(enrolled_at))
              or (status = 'reserved' and reserved_until > now())))
       >= (case v_level when 'experienced' then 20 when 'trusted' then 10 else 5 end) then
        raise exception 'limit_reached' using errcode = '22023';
    end if;

    insert into public.test_assignments (test_id, developer_id, tester_id)
    values (p_test_id, v_test.owner_id, v_tester)
    on conflict (test_id, tester_id) do update set reserved_until = excluded.reserved_until;
end
$$;

create function public.submit_feedback(
    p_test_id uuid, p_kind text, p_worked text, p_failed text, p_improve text
)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.submit_feedback(p_test_id, p_kind, p_worked, p_failed, p_improve) $$;

-- Para el desarrollador: numera a los testers sin revelar quienes son.
create function public.app_feedback(p_app_id uuid)
returns table (tester_number integer, kind text, worked text, failed text, improve text,
               created_at timestamptz)
language sql stable security invoker set search_path = ''
as $$
    select ta.number, f.kind, f.worked, f.failed, f.improve, f.created_at
    from (select a.id, a.test_id,
                 (row_number() over (order by a.created_at, a.id))::integer as number
          from public.test_assignments a
          join public.tests t on t.id = a.test_id
          where t.app_id = p_app_id and t.owner_id = testbridge_private.current_profile_id()) ta
    join public.feedback f on f.assignment_id = ta.id
    order by f.created_at desc
$$;

drop function public.my_tests();
create function public.my_tests()
returns table (test_id uuid, name text, package_name text, description text, icon_path text,
               status text, reserved_until timestamptz, day_number integer, opt_in_url text,
               completed_days integer, done_today boolean, is_over boolean, next_day_at timestamptz,
               evidence_due boolean, evidence_count integer, blocks_screenshots boolean,
               assignment_id uuid, intermediate_sent boolean, intermediate_open boolean,
               requirements_met boolean, final_open boolean, final_from timestamptz,
               final_until timestamptz)
language sql stable security invoker set search_path = ''
as $$
    select t.id, a.name, a.package_name, a.description, a.icon_path,
           -- Sin feedback final dentro del plazo, la prueba quedo sin completar.
           case when ta.status = 'active' and testbridge_private.final_deadline_passed(ta.enrolled_at)
                then 'abandoned' else ta.status end,
           ta.reserved_until,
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
           (d.today + 1)::timestamp at time zone 'UTC',
           testbridge_private.evidence_due(ta.id),
           (select count(*)::integer from public.check_ins c
             where c.assignment_id = ta.id and c.status = 'accepted' and c.screenshot_path is not null),
           a.blocks_screenshots,
           ta.id,
           f.intermediate_sent,
           ta.status = 'active' and not f.intermediate_sent
               and d.today between ta.enrolled_on + 6 and ta.enrolled_on + 13,
           coalesce(r.met, false),
           ta.status = 'active' and coalesce(r.met, false)
               and now() >= ta.enrolled_at + interval '336 hours'
               and not testbridge_private.final_deadline_passed(ta.enrolled_at),
           ta.enrolled_at + interval '336 hours',
           ta.enrolled_at + interval '408 hours'
    from public.test_assignments ta
    cross join (select (now() at time zone 'UTC')::date as today) d
    join public.tests t on t.id = ta.test_id
    join public.apps a on a.id = t.app_id
    left join public.test_links l on l.test_id = t.id
    cross join lateral (select exists (
        select 1 from public.feedback x where x.assignment_id = ta.id and x.kind = 'intermediate'
    ) as intermediate_sent) f
    cross join lateral (select testbridge_private.requirements_met(ta.id) as met) r
    where ta.tester_id = testbridge_private.current_profile_id()
      and (ta.status in ('active', 'submitted', 'approved', 'rejected', 'abandoned')
           or (ta.status = 'reserved' and ta.reserved_until > now()))
    order by ta.created_at desc
$$;

revoke all on function testbridge_private.final_deadline_passed(timestamptz),
    testbridge_private.requirements_met(uuid),
    testbridge_private.submit_feedback(uuid, text, text, text, text),
    public.submit_feedback(uuid, text, text, text, text), public.app_feedback(uuid), public.my_tests()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.final_deadline_passed(timestamptz),
    testbridge_private.requirements_met(uuid),
    testbridge_private.submit_feedback(uuid, text, text, text, text),
    public.submit_feedback(uuid, text, text, text, text), public.app_feedback(uuid), public.my_tests()
    to authenticated;

commit;
