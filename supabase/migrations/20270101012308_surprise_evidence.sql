-- TestBridge / Etapa B. Capturas en dos dias sorpresa, con una alternativa para
-- las apps que no permiten capturas de pantalla.
begin;

alter table public.apps add column blocks_screenshots boolean not null default false;

-- Dias sorpresa. El cliente no puede leerlos: solo sabe si hoy debe enviar evidencia.
create table public.evidence_requests (
    assignment_id uuid not null references public.test_assignments(id),
    requested_on date not null,
    created_at timestamptz not null default now(),
    primary key (assignment_id, requested_on)
);
alter table public.evidence_requests enable row level security;
revoke all on table public.evidence_requests from public, anon, authenticated, service_role;
grant select on table public.evidence_requests to service_role;

-- alternative: captura de "Informacion de la aplicacion" mas un texto.
-- needs_review: el desarrollador no aviso que su app bloquea las capturas.
alter table public.check_ins
    add column evidence_kind text check (evidence_kind in ('screenshot', 'alternative')),
    add column evidence_note text check (char_length(evidence_note) <= 1000),
    add column evidence_at timestamptz,
    add column needs_review boolean not null default false,
    add constraint check_ins_alternative_note check (
        evidence_kind is distinct from 'alternative'
        or char_length(btrim(coalesce(evidence_note, ''))) >= 20
    );

-- Completa dos dias entre evidencias enviadas y pedidos vigentes. Si un pedido
-- vencio sin evidencia, elige otro dia al azar de los que quedan.
create function testbridge_private.ensure_evidence_days(p_assignment uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_enrolled date;
    v_today date := (now() at time zone 'UTC')::date;
    v_missing integer;
begin
    select enrolled_on into v_enrolled from public.test_assignments
     where id = p_assignment and status = 'active';
    if not found then
        return;
    end if;
    select 2
        - (select count(*) from public.check_ins
            where assignment_id = p_assignment and status = 'accepted' and screenshot_path is not null)
        - (select count(*) from public.evidence_requests r
            where r.assignment_id = p_assignment and r.requested_on >= v_today
              and not exists (select 1 from public.check_ins c
                              where c.assignment_id = p_assignment
                                and c.activity_date = r.requested_on
                                and c.status = 'accepted' and c.screenshot_path is not null))
      into v_missing;
    if v_missing <= 0 then
        return;
    end if;
    -- El primer dia no se usa: la persona recien esta conociendo la app.
    insert into public.evidence_requests (assignment_id, requested_on)
    select p_assignment, v_enrolled + n
      from generate_series(greatest(v_today - v_enrolled, 1), 13) n
     where not exists (select 1 from public.evidence_requests r
                       where r.assignment_id = p_assignment and r.requested_on = v_enrolled + n)
     order by random()
     limit v_missing;
end
$$;

-- El pedido se conoce recien despues de registrar la actividad de ese dia.
create function testbridge_private.evidence_due(p_assignment uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (
        select 1 from public.evidence_requests r
        join public.test_assignments ta on ta.id = r.assignment_id
        join public.tests t on t.id = ta.test_id
        join public.check_ins c on c.assignment_id = ta.id and c.activity_date = r.requested_on
        where r.assignment_id = p_assignment
          and r.requested_on = (now() at time zone 'UTC')::date
          and ta.tester_id = testbridge_private.current_profile_id()
          and ta.status = 'active' and t.status = 'running'
          and testbridge_private.is_approved_app(t.app_id)
          and testbridge_private.can_participate()
          and c.status = 'accepted' and c.screenshot_path is null
    )
$$;

update storage.buckets
   set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg']
 where id = 'testbridge-screenshots';

create function testbridge_private.can_upload_screenshot(object_name text)
returns boolean language sql volatile security definer set search_path = ''
as $$
    select case when object_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.]jpg$' then
        testbridge_private.evidence_due(split_part(object_name, '/', 1)::uuid)
        and (select count(*) from storage.objects o
             where o.bucket_id = 'testbridge-screenshots'
               and starts_with(o.name, split_part(object_name, '/', 1) || '/')
               and o.created_at > now() - interval '1 day') < 10
    else false end
$$;

create policy testbridge_screenshots_upload on storage.objects for insert to authenticated
    with check (bucket_id = 'testbridge-screenshots' and testbridge_private.can_upload_screenshot(name));

-- Solo el tester. El desarrollador no ve las capturas; la revision va por el servidor.
create policy testbridge_screenshots_read on storage.objects for select to authenticated
    using (bucket_id = 'testbridge-screenshots' and exists (
        select 1 from public.test_assignments ta
        where ta.id::text = split_part(objects.name, '/', 1)
          and ta.tester_id = (select testbridge_private.current_profile_id())
    ));

create function testbridge_private.submit_evidence(
    p_test_id uuid, p_path text, p_alternative boolean, p_note text
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_assignment uuid;
    v_blocks boolean;
    v_alternative boolean := coalesce(p_alternative, false);
begin
    select id into v_tester from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select ta.id, a.blocks_screenshots into v_assignment, v_blocks
      from public.test_assignments ta
      join public.tests t on t.id = ta.test_id
      join public.apps a on a.id = t.app_id
     where ta.test_id = p_test_id and ta.tester_id = v_tester;
    if not found or not testbridge_private.evidence_due(v_assignment) then
        raise exception 'evidence_closed' using errcode = '22023';
    end if;
    if v_alternative and char_length(btrim(coalesce(p_note, ''))) not between 20 and 1000 then
        raise exception 'note_required' using errcode = '22023';
    end if;
    -- Una carga vieja no puede pasar por la evidencia de otro dia.
    if p_path is null or p_path !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.]jpg$'
       or not exists (
        select 1 from storage.objects
        where bucket_id = 'testbridge-screenshots' and name = p_path
          and starts_with(name, v_assignment::text || '/')
          and (created_at at time zone 'UTC')::date = (now() at time zone 'UTC')::date
    ) then
        raise exception 'screenshot_missing' using errcode = '22023';
    end if;
    update public.check_ins
       set screenshot_path = p_path,
           evidence_kind = case when v_alternative then 'alternative' else 'screenshot' end,
           evidence_note = case when v_alternative then btrim(p_note) end,
           evidence_at = now(),
           needs_review = v_alternative and not v_blocks
     where assignment_id = v_assignment
       and activity_date = (now() at time zone 'UTC')::date;
end
$$;

-- Mismas funciones que antes, mas la eleccion de los dias sorpresa.
create or replace function testbridge_private.start_test(p_test_id uuid)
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
    perform testbridge_private.ensure_evidence_days(v_current.id);
    update public.tests set status = 'running' where id = p_test_id and status = 'recruiting';
end
$$;

create or replace function testbridge_private.finish_session()
returns text language plpgsql security definer set search_path = ''
as $$
declare
    v_tester uuid;
    v_session public.test_sessions%rowtype;
    v_assignment public.test_assignments%rowtype;
    v_seconds integer;
    v_recorded boolean;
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
    v_recorded := found;
    perform testbridge_private.ensure_evidence_days(v_assignment.id);
    return case when v_recorded then 'recorded' else 'already' end;
end
$$;

-- La publicacion ahora recibe si la app bloquea las capturas. El valor por
-- defecto permite que las versiones anteriores de la app sigan publicando.
drop function public.submit_app(text, text, text, text, text);
drop function testbridge_private.submit_app(text, text, text, text, text);
create function testbridge_private.submit_app(
    p_name text, p_package_name text, p_description text, p_opt_in_url text, p_icon_path text,
    p_blocks_screenshots boolean
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
    v_owner uuid;
    v_app uuid;
    v_test uuid;
    v_link text;
begin
    -- El bloqueo ordena los envios simultaneos de una misma cuenta.
    select id into v_owner from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    if char_length(btrim(coalesce(p_name, ''))) not between 1 and 100
       or char_length(btrim(coalesce(p_description, ''))) not between 1 and 4000
       or p_package_name is null or p_opt_in_url is null then
        raise exception 'invalid_data' using errcode = '22023';
    end if;
    -- El enlace debe ser el de la prueba de esa misma app.
    foreach v_link in array array[
        'https://play.google.com/apps/testing/' || p_package_name,
        'https://play.google.com/store/apps/details?id=' || p_package_name
    ] loop
        exit when p_opt_in_url = v_link
            or (starts_with(p_opt_in_url, v_link)
                and substr(p_opt_in_url, char_length(v_link) + 1, 1) in ('/', '?', '&', '#'));
        v_link := null;
    end loop;
    if v_link is null then
        raise exception 'link_mismatch' using errcode = '22023';
    end if;
    if not exists (
        select 1 from storage.objects
        where bucket_id = 'testbridge-app-icons' and name = p_icon_path
          and starts_with(name, v_owner::text || '/')
    ) then
        raise exception 'icon_missing' using errcode = '22023';
    end if;
    if exists (
        select 1 from public.apps where owner_id = v_owner
          and package_name = p_package_name and status in ('pending_review', 'approved')
    ) then
        raise exception 'app_duplicate' using errcode = '23505';
    end if;
    if (select count(*) from public.apps
        where owner_id = v_owner and status = 'pending_review') >= 5 then
        raise exception 'too_many_pending' using errcode = '22023';
    end if;

    insert into public.apps (owner_id, name, package_name, description, icon_path, blocks_screenshots)
    values (v_owner, btrim(p_name), p_package_name, btrim(p_description), p_icon_path,
            coalesce(p_blocks_screenshots, false))
    returning id into v_app;
    insert into public.tests (app_id, owner_id) values (v_app, v_owner) returning id into v_test;
    insert into public.test_links (test_id, opt_in_url) values (v_test, v_link);
    return v_app;
end
$$;

create function public.submit_app(
    p_name text, p_package_name text, p_description text, p_opt_in_url text, p_icon_path text,
    p_blocks_screenshots boolean default false
)
returns uuid language sql security invoker set search_path = ''
as $$
    select testbridge_private.submit_app(p_name, p_package_name, p_description, p_opt_in_url,
                                         p_icon_path, p_blocks_screenshots)
$$;

create function public.submit_evidence(
    p_test_id uuid, p_path text, p_alternative boolean default false, p_note text default null
)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.submit_evidence(p_test_id, p_path, p_alternative, p_note) $$;

drop function public.my_tests();
create function public.my_tests()
returns table (test_id uuid, name text, package_name text, description text, icon_path text,
               status text, reserved_until timestamptz, day_number integer, opt_in_url text,
               completed_days integer, done_today boolean, is_over boolean, next_day_at timestamptz,
               evidence_due boolean, evidence_count integer, blocks_screenshots boolean,
               assignment_id uuid)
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
           (d.today + 1)::timestamp at time zone 'UTC',
           testbridge_private.evidence_due(ta.id),
           (select count(*)::integer from public.check_ins c
             where c.assignment_id = ta.id and c.status = 'accepted' and c.screenshot_path is not null),
           a.blocks_screenshots,
           ta.id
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

revoke all on function testbridge_private.ensure_evidence_days(uuid),
    testbridge_private.evidence_due(uuid), testbridge_private.can_upload_screenshot(text),
    testbridge_private.submit_evidence(uuid, text, boolean, text),
    testbridge_private.submit_app(text, text, text, text, text, boolean),
    public.submit_app(text, text, text, text, text, boolean),
    public.submit_evidence(uuid, text, boolean, text), public.my_tests()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.evidence_due(uuid),
    testbridge_private.can_upload_screenshot(text),
    testbridge_private.submit_evidence(uuid, text, boolean, text),
    testbridge_private.submit_app(text, text, text, text, text, boolean),
    public.submit_app(text, text, text, text, text, boolean),
    public.submit_evidence(uuid, text, boolean, text), public.my_tests()
    to authenticated;

-- Pruebas que ya estaban en marcha.
select testbridge_private.ensure_evidence_days(id)
from public.test_assignments where status = 'active';

commit;
