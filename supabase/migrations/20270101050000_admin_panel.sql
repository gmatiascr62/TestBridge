-- TestBridge / Etapa C. Panel de administracion: revisar apps y decidir pruebas
-- objetadas o marcadas. No acredita saldo.
begin;

-- Las cuentas se agregan a mano en la base. Ningun cliente puede leer ni escribir esta tabla.
create table testbridge_private.admins (
    profile_id uuid primary key references public.profiles(id),
    created_at timestamptz not null default now()
);
alter table testbridge_private.admins enable row level security;
revoke all on table testbridge_private.admins from public, anon, authenticated, service_role;

-- Los ven el desarrollador y el tester de cada caso con la RLS que ya existe.
alter table public.apps add column rejection_reason text
    check (char_length(btrim(rejection_reason)) between 10 and 1000);
alter table public.test_assignments add column decision_reason text
    check (char_length(btrim(decision_reason)) between 10 and 1000);

-- Registro de quien decidio que y cuando. Sin acceso para los clientes.
create table public.admin_decisions (
    id uuid primary key default gen_random_uuid(),
    admin_id uuid not null references public.profiles(id),
    app_id uuid references public.apps(id),
    assignment_id uuid references public.test_assignments(id),
    approved boolean not null,
    reason text,
    created_at timestamptz not null default now(),
    check (num_nonnulls(app_id, assignment_id) = 1)
);
create index admin_decisions_app_idx on public.admin_decisions(app_id);
create index admin_decisions_assignment_idx on public.admin_decisions(assignment_id);
create index admin_decisions_admin_idx on public.admin_decisions(admin_id);
alter table public.admin_decisions enable row level security;
revoke all on table public.admin_decisions from public, anon, authenticated, service_role;
grant select on table public.admin_decisions to service_role;

create function testbridge_private.is_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
    select testbridge_private.can_participate() and exists (
        select 1 from testbridge_private.admins
        where profile_id = testbridge_private.current_profile_id())
$$;

-- Iconos y capturas, solo lectura.
create policy testbridge_admin_read on storage.objects for select to authenticated
    using (bucket_id in ('testbridge-app-icons', 'testbridge-screenshots')
           and (select testbridge_private.is_admin()));

-- Los mismos minimos que exige el libro mayor para acreditar una recompensa.
create function testbridge_private.can_be_approved(p_assignment uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    select (select count(*) >= 12 and count(*) filter (where screenshot_path is not null) >= 2
            from public.check_ins where assignment_id = p_assignment and status = 'accepted')
       and (select count(*) from public.feedback
            where assignment_id = p_assignment and kind in ('intermediate', 'final')) = 2
$$;

-- Objetadas, o marcadas una vez que el desarrollador acepto o se le vencio el plazo.
create function testbridge_private.awaits_decision(p_assignment uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (
        select 1 from public.test_assignments ta
        where ta.id = p_assignment and ta.status = 'submitted' and (
            ta.objected_at is not null
            or ((ta.developer_accepted_at is not null or now() >= ta.submitted_at + interval '72 hours')
                and testbridge_private.needs_manual_review(ta.id)))
    )
$$;

create function testbridge_private.admin_apps()
returns table (app_id uuid, name text, package_name text, description text, icon_path text,
               blocks_screenshots boolean, opt_in_url text, created_at timestamptz,
               used_by_others boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
    if not testbridge_private.is_admin() then
        raise exception 'not_admin' using errcode = '42501';
    end if;
    return query
    select a.id, a.name, a.package_name, a.description, a.icon_path, a.blocks_screenshots,
           (select l.opt_in_url from public.tests t join public.test_links l on l.test_id = t.id
             where t.app_id = a.id order by t.created_at limit 1),
           a.created_at,
           exists (select 1 from public.apps x
                   where x.package_name = a.package_name and x.owner_id <> a.owner_id
                     and x.status in ('pending_review', 'approved'))
    from public.apps a
    where a.status = 'pending_review'
    order by a.created_at, a.id;
end
$$;

-- No devuelve nombre, correo ni identificador de perfil del tester.
create function testbridge_private.admin_cases()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
begin
    if not testbridge_private.is_admin() then
        raise exception 'not_admin' using errcode = '42501';
    end if;
    return (
        select coalesce(jsonb_agg(jsonb_build_object(
            'assignment_id', ta.id,
            'app_name', a.name,
            'package_name', a.package_name,
            'icon_path', a.icon_path,
            'blocks_screenshots', a.blocks_screenshots,
            'available', a.status = 'approved' and t.status in ('running', 'completed'),
            'tester_number', (
                select count(*) from public.test_assignments x join public.tests xt on xt.id = x.test_id
                 where xt.app_id = a.id and (x.created_at, x.id) <= (ta.created_at, ta.id)),
            'enrolled_on', ta.enrolled_on,
            'submitted_at', ta.submitted_at,
            'developer_accepted', ta.developer_accepted_at is not null,
            'can_be_approved', testbridge_private.can_be_approved(ta.id),
            'days', (
                select coalesce(jsonb_agg(jsonb_build_object(
                    'number', c.activity_date - ta.enrolled_on + 1,
                    'date', c.activity_date, 'seconds', c.session_seconds,
                    'accepted', c.status = 'accepted', 'needs_review', c.needs_review,
                    'kind', c.evidence_kind, 'note', c.evidence_note, 'path', c.screenshot_path
                ) order by c.activity_date), '[]')
                from public.check_ins c where c.assignment_id = ta.id),
            'feedback', (
                select coalesce(jsonb_agg(jsonb_build_object(
                    'kind', f.kind, 'worked', f.worked, 'failed', f.failed, 'improve', f.improve
                ) order by f.kind desc), '[]')
                from public.feedback f where f.assignment_id = ta.id),
            'objection', (
                select jsonb_build_object('reason', o.reason, 'details', o.details,
                                          'created_at', o.created_at, 'reply', o.reply)
                from public.objections o where o.assignment_id = ta.id)
        ) order by ta.submitted_at, ta.id), '[]')
        from public.test_assignments ta
        join public.tests t on t.id = ta.test_id
        join public.apps a on a.id = t.app_id
        where ta.status = 'submitted' and testbridge_private.awaits_decision(ta.id)
    );
end
$$;

create function testbridge_private.admin_decide_app(p_app_id uuid, p_approve boolean, p_reason text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
    if not testbridge_private.is_admin() then
        raise exception 'not_admin' using errcode = '42501';
    end if;
    perform 1 from public.apps where id = p_app_id and status = 'pending_review' for update;
    if not found or p_approve is null then
        raise exception 'already_decided' using errcode = '22023';
    end if;
    if not p_approve and (v_reason is null or char_length(v_reason) not between 10 and 1000) then
        raise exception 'reason_required' using errcode = '22023';
    end if;
    if p_approve then
        v_reason := null;
    end if;
    update public.apps
       set status = case when p_approve then 'approved' else 'rejected' end, rejection_reason = v_reason
     where id = p_app_id;
    -- PILOTO: al aprobar se abre la prueba sin pago. En la Etapa D la abre el pago confirmado.
    update public.tests
       set status = case when p_approve then 'recruiting' else 'cancelled' end
     where app_id = p_app_id and status = 'pending_payment';
    insert into public.admin_decisions (admin_id, app_id, approved, reason)
    values (testbridge_private.current_profile_id(), p_app_id, p_approve, v_reason);
end
$$;

-- p_reply_seen: si habia respuesta del tester en pantalla. Evita decidir sin
-- leer una respuesta que llego mientras la pagina estaba abierta.
create function testbridge_private.admin_decide_test(
    p_assignment_id uuid, p_approve boolean, p_reason text, p_reply_seen boolean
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
    update public.test_assignments
       set status = case when p_approve then 'approved' else 'rejected' end,
           approved_at = case when p_approve then now() end,
           ended_at = case when p_approve then ended_at else now() end,
           end_reason = case when p_approve then end_reason else 'platform' end,
           objection_resolved_at = now(),
           decision_reason = v_reason
     where id = p_assignment_id;
    insert into public.admin_decisions (admin_id, assignment_id, approved, reason)
    values (testbridge_private.current_profile_id(), p_assignment_id, p_approve, v_reason);
end
$$;

create function public.is_admin()
returns boolean language sql stable security invoker set search_path = ''
as $$ select testbridge_private.is_admin() $$;

create function public.admin_apps()
returns table (app_id uuid, name text, package_name text, description text, icon_path text,
               blocks_screenshots boolean, opt_in_url text, created_at timestamptz,
               used_by_others boolean)
language sql stable security invoker set search_path = ''
as $$ select * from testbridge_private.admin_apps() $$;

create function public.admin_cases()
returns jsonb language sql stable security invoker set search_path = ''
as $$ select testbridge_private.admin_cases() $$;

create function public.admin_decide_app(p_app_id uuid, p_approve boolean, p_reason text default null)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.admin_decide_app(p_app_id, p_approve, p_reason) $$;

create function public.admin_decide_test(
    p_assignment_id uuid, p_approve boolean, p_reason text, p_reply_seen boolean
)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.admin_decide_test(p_assignment_id, p_approve, p_reason, p_reply_seen) $$;

-- Mismas funciones que antes, mas el motivo de la decision.
drop function public.app_testers(uuid);
drop function testbridge_private.app_testers(uuid);
create function testbridge_private.app_testers(p_app_id uuid)
returns table (assignment_id uuid, tester_number integer, status text, day_number integer,
               completed_days integer, evidence_count integer, review_until timestamptz,
               can_review boolean, accepted boolean, objection_reason text,
               objection_details text, objection_reply text, decision_reason text)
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
           o.reason, o.details, o.reply, ta.decision_reason
    from (select a.*, (row_number() over (order by a.created_at, a.id))::integer as number
          from public.test_assignments a
          join public.tests t on t.id = a.test_id
          where t.app_id = p_app_id and t.owner_id = testbridge_private.current_profile_id()
            and testbridge_private.can_participate()) ta
    left join public.objections o on o.assignment_id = ta.id
    where ta.enrolled_at is not null
    order by ta.number
$$;

create function public.app_testers(p_app_id uuid)
returns table (assignment_id uuid, tester_number integer, status text, day_number integer,
               completed_days integer, evidence_count integer, review_until timestamptz,
               can_review boolean, accepted boolean, objection_reason text,
               objection_details text, objection_reply text, decision_reason text)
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
               objection_details text, objection_reply text, decision_reason text)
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
           o.reason, o.details, o.reply, ta.decision_reason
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

revoke all on function testbridge_private.is_admin(), testbridge_private.can_be_approved(uuid),
    testbridge_private.awaits_decision(uuid), testbridge_private.admin_apps(),
    testbridge_private.admin_cases(), testbridge_private.admin_decide_app(uuid, boolean, text),
    testbridge_private.admin_decide_test(uuid, boolean, text, boolean),
    testbridge_private.app_testers(uuid),
    public.is_admin(), public.admin_apps(), public.admin_cases(),
    public.admin_decide_app(uuid, boolean, text),
    public.admin_decide_test(uuid, boolean, text, boolean),
    public.app_testers(uuid), public.my_tests()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.is_admin(), testbridge_private.admin_apps(),
    testbridge_private.admin_cases(), testbridge_private.admin_decide_app(uuid, boolean, text),
    testbridge_private.admin_decide_test(uuid, boolean, text, boolean),
    testbridge_private.app_testers(uuid),
    public.is_admin(), public.admin_apps(), public.admin_cases(),
    public.admin_decide_app(uuid, boolean, text),
    public.admin_decide_test(uuid, boolean, text, boolean),
    public.app_testers(uuid), public.my_tests()
    to authenticated;

commit;
