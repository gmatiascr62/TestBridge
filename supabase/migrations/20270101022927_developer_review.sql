-- TestBridge / Etapa C. Revision del desarrollador: aceptar u objetar una prueba
-- terminada, respuesta del tester y cierre automatico. No acredita saldo.
begin;

create table public.objections (
    assignment_id uuid primary key references public.test_assignments(id),
    reason text not null check (reason in ('meaningless_feedback', 'not_used', 'other')),
    details text not null check (char_length(btrim(details)) between 20 and 1000),
    created_at timestamptz not null default now(),
    reply text check (char_length(btrim(reply)) between 10 and 1000),
    replied_at timestamptz,
    check ((reply is null) = (replied_at is null))
);
alter table public.objections enable row level security;
revoke all on table public.objections from public, anon, authenticated, service_role;
grant select on table public.objections to authenticated, service_role;
create policy objections_read_participants on public.objections for select to authenticated
    using (exists (
        select 1 from public.test_assignments ta
        where ta.id = objections.assignment_id and (
            ta.tester_id = (select testbridge_private.current_profile_id())
            or ta.developer_id = (select testbridge_private.current_profile_id())
        )
    ));

-- Tambien en la asignacion: asi el cierre automatico y una objecion simultanea
-- compiten por la misma fila y nunca se aprueba una prueba objetada.
alter table public.test_assignments add column objected_at timestamptz;

-- Casos que decide una persona aunque el desarrollador acepte o no responda.
create function testbridge_private.needs_manual_review(p_assignment uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    -- Revalidar al aprobar: se pudo invalidar una evidencia despues del envio.
    select not exists (
        select 1 from public.test_assignments ta
        join public.tests t on t.id = ta.test_id
        where ta.id = p_assignment and t.status in ('running', 'completed')
          and testbridge_private.is_approved_app(t.app_id)
    )
    or exists (select 1 from public.check_ins
               where assignment_id = p_assignment and needs_review)
    or not (select count(*) >= 12 and count(*) filter (where screenshot_path is not null) >= 2
            from public.check_ins where assignment_id = p_assignment and status = 'accepted')
    or (select count(*) from public.feedback
        where assignment_id = p_assignment and kind in ('intermediate', 'final')) <> 2
$$;

create function testbridge_private.review_test(
    p_assignment_id uuid, p_accept boolean, p_reason text, p_details text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_developer uuid;
    v_assignment public.test_assignments%rowtype;
begin
    select id into v_developer from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select * into v_assignment from public.test_assignments
     where id = p_assignment_id and developer_id = v_developer
     for update;
    if not found or p_accept is null or v_assignment.status <> 'submitted'
       or v_assignment.developer_accepted_at is not null or v_assignment.objected_at is not null
       or now() >= v_assignment.submitted_at + interval '72 hours' then
        raise exception 'review_closed' using errcode = '22023';
    end if;
    if p_accept then
        if testbridge_private.needs_manual_review(v_assignment.id) then
            update public.test_assignments set developer_accepted_at = now()
             where id = v_assignment.id;
        else
            update public.test_assignments
               set developer_accepted_at = now(), status = 'approved', approved_at = now()
             where id = v_assignment.id;
        end if;
        return;
    end if;
    if p_reason is null or p_reason not in ('meaningless_feedback', 'not_used', 'other')
       or char_length(btrim(coalesce(p_details, ''))) not between 20 and 1000 then
        raise exception 'objection_incomplete' using errcode = '22023';
    end if;
    insert into public.objections (assignment_id, reason, details)
    values (v_assignment.id, p_reason, btrim(p_details));
    update public.test_assignments set objected_at = now() where id = v_assignment.id;
end
$$;

create function testbridge_private.reply_objection(p_test_id uuid, p_reply text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_assignment uuid;
begin
    select id into v_tester from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select id into v_assignment from public.test_assignments
     where test_id = p_test_id and tester_id = v_tester and status = 'submitted'
     for update;
    if not found or not exists (select 1 from public.objections
                                where assignment_id = v_assignment and reply is null) then
        raise exception 'reply_closed' using errcode = '22023';
    end if;
    if char_length(btrim(coalesce(p_reply, ''))) not between 10 and 1000 then
        raise exception 'reply_short' using errcode = '22023';
    end if;
    update public.objections set reply = btrim(p_reply), replied_at = now()
     where assignment_id = v_assignment;
end
$$;

-- Cierre automatico: aprueba lo que nadie objeto en 3 dias y cierra las pruebas
-- sin feedback final. Lo ejecuta la base cada hora; los clientes no pueden llamarlo.
create function testbridge_private.close_assignments()
returns void language plpgsql security definer set search_path = ''
as $$
begin
    update public.test_assignments
       set status = 'approved', approved_at = now()
     where status = 'submitted' and objected_at is null
       and submitted_at <= now() - interval '72 hours'
       and not testbridge_private.needs_manual_review(id);
    update public.test_assignments
       set status = 'abandoned', ended_at = now(), end_reason = 'tester'
     where status = 'active' and testbridge_private.final_deadline_passed(enrolled_at)
       -- No atribuir abandono al tester si se retiro la app o se cancelo la prueba.
       and exists (select 1 from public.tests t where t.id = test_assignments.test_id
                   and t.status = 'running' and testbridge_private.is_approved_app(t.app_id));
end
$$;

-- Avance de cada tester para el dueno de la app, sin identificarlo. La numeracion
-- es la misma que en app_feedback().
create function testbridge_private.app_testers(p_app_id uuid)
returns table (assignment_id uuid, tester_number integer, status text, day_number integer,
               completed_days integer, evidence_count integer, review_until timestamptz,
               can_review boolean, accepted boolean, objection_reason text,
               objection_details text, objection_reply text)
language sql stable security definer set search_path = ''
as $$
    select ta.id, ta.number,
           case when ta.status = 'active' and testbridge_private.final_deadline_passed(ta.enrolled_at)
                    and exists(select 1 from public.tests t where t.id = ta.test_id
                        and t.status = 'running' and testbridge_private.is_approved_app(t.app_id))
                then 'abandoned' else ta.status end,
           least(14, (now() at time zone 'UTC')::date - ta.enrolled_on + 1),
           (select count(*)::integer from public.check_ins c
             where c.assignment_id = ta.id and c.status = 'accepted'),
           (select count(*)::integer from public.check_ins c
             where c.assignment_id = ta.id and c.status = 'accepted' and c.screenshot_path is not null),
           ta.submitted_at + interval '72 hours',
           ta.status = 'submitted' and ta.objected_at is null and ta.developer_accepted_at is null
               and now() < ta.submitted_at + interval '72 hours',
           ta.developer_accepted_at is not null,
           o.reason, o.details, o.reply
    from (select a.*, (row_number() over (order by a.created_at, a.id))::integer as number
          from public.test_assignments a
          join public.tests t on t.id = a.test_id
          where t.app_id = p_app_id and t.owner_id = testbridge_private.current_profile_id()
            and testbridge_private.can_participate()) ta
    left join public.objections o on o.assignment_id = ta.id
    where ta.enrolled_at is not null
    order by ta.number
$$;

create function public.review_test(
    p_assignment_id uuid, p_accept boolean, p_reason text default null, p_details text default null
)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.review_test(p_assignment_id, p_accept, p_reason, p_details) $$;

create function public.reply_objection(p_test_id uuid, p_reply text)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.reply_objection(p_test_id, p_reply) $$;

create function public.app_testers(p_app_id uuid)
returns table (assignment_id uuid, tester_number integer, status text, day_number integer,
               completed_days integer, evidence_count integer, review_until timestamptz,
               can_review boolean, accepted boolean, objection_reason text,
               objection_details text, objection_reply text)
language sql stable security invoker set search_path = ''
as $$ select * from testbridge_private.app_testers(p_app_id) $$;

drop function public.my_tests();
create function public.my_tests()
returns table (test_id uuid, name text, package_name text, description text, icon_path text,
               status text, reserved_until timestamptz, day_number integer, opt_in_url text,
               completed_days integer, done_today boolean, is_over boolean, next_day_at timestamptz,
               evidence_due boolean, evidence_count integer, blocks_screenshots boolean,
               assignment_id uuid, intermediate_sent boolean, intermediate_open boolean,
               requirements_met boolean, final_open boolean, final_from timestamptz,
               final_until timestamptz, review_until timestamptz, objection_reason text,
               objection_details text, objection_reply text)
language sql stable security invoker set search_path = ''
as $$
    select t.id, a.name, a.package_name, a.description, a.icon_path,
           -- Sin feedback final dentro del plazo, la prueba quedo sin completar.
           case when ta.status = 'active' and testbridge_private.final_deadline_passed(ta.enrolled_at)
                    and t.status = 'running' and testbridge_private.is_approved_app(t.app_id)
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
           ta.enrolled_at + interval '408 hours',
           ta.submitted_at + interval '72 hours',
           o.reason, o.details, o.reply
    from public.test_assignments ta
    cross join (select (now() at time zone 'UTC')::date as today) d
    join public.tests t on t.id = ta.test_id
    join public.apps a on a.id = t.app_id
    left join public.test_links l on l.test_id = t.id
    left join public.objections o on o.assignment_id = ta.id
    cross join lateral (select exists (
        select 1 from public.feedback x where x.assignment_id = ta.id and x.kind = 'intermediate'
    ) as intermediate_sent) f
    cross join lateral (select testbridge_private.requirements_met(ta.id) as met) r
    where ta.tester_id = testbridge_private.current_profile_id()
      and (ta.status in ('active', 'submitted', 'approved', 'rejected', 'abandoned')
           or (ta.status = 'reserved' and ta.reserved_until > now()))
    order by ta.created_at desc
$$;

revoke all on function testbridge_private.needs_manual_review(uuid),
    testbridge_private.close_assignments(),
    testbridge_private.review_test(uuid, boolean, text, text),
    testbridge_private.reply_objection(uuid, text), testbridge_private.app_testers(uuid),
    public.review_test(uuid, boolean, text, text), public.reply_objection(uuid, text),
    public.app_testers(uuid), public.my_tests()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.review_test(uuid, boolean, text, text),
    testbridge_private.reply_objection(uuid, text), testbridge_private.app_testers(uuid),
    public.review_test(uuid, boolean, text, text), public.reply_objection(uuid, text),
    public.app_testers(uuid), public.my_tests()
    to authenticated;

-- pg_cron existe en Supabase, pero no en un PostgreSQL comun de pruebas.
do $$
begin
    if exists (select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
        create extension if not exists pg_cron;
        perform cron.schedule('testbridge-close-assignments', '7 * * * *',
                              'select testbridge_private.close_assignments()');
    else
        raise notice 'pg_cron no disponible: cierre automatico sin programar';
    end if;
end $$;

commit;
