-- TestBridge / Etapa A. Esquema inicial; no habilita cobros ni retiros reales.
begin;

create schema if not exists testbridge_private;
revoke all on schema testbridge_private from public, anon, authenticated;
grant usage on schema testbridge_private to authenticated, service_role;

-- Una identidad de producto por auth.users. La identidad contable puede
-- conservarse sin vincularla a la cuenta de acceso cuando esta se elimina.
create table public.profiles (
    id uuid primary key default gen_random_uuid(),
    auth_user_id uuid unique references auth.users(id) on delete set null,
    display_name text check (char_length(display_name) <= 100),
    adult_confirmed_at timestamptz,
    status text not null default 'active'
        check (status in ('active', 'suspended', 'closed')),
    tester_level text not null default 'new'
        check (tester_level in ('new', 'trusted', 'experienced')),
    created_at timestamptz not null default now()
);

create table public.apps (
    id uuid primary key default gen_random_uuid(),
    owner_id uuid not null references public.profiles(id),
    name text not null check (char_length(btrim(name)) between 1 and 100),
    package_name text not null constraint apps_package_name_format check (
        char_length(package_name) between 3 and 255
        and package_name collate "C" ~ '^[A-Za-z][A-Za-z0-9_]*([.][A-Za-z][A-Za-z0-9_]*)+$'
    ),
    description text not null default '' check (char_length(description) <= 4000),
    status text not null default 'pending_review'
        check (status in ('pending_review', 'approved', 'rejected', 'archived')),
    created_at timestamptz not null default now(),
    unique (id, owner_id)
);
create index apps_owner_idx on public.apps(owner_id);

-- Una prueba pertenece a una app; una sustitucion no modifica la duracion
-- individual de las asignaciones. Los importes son los acordados en roadmap.
create table public.tests (
    id uuid primary key default gen_random_uuid(),
    app_id uuid not null,
    owner_id uuid not null,
    status text not null default 'pending_payment'
        check (status in ('pending_payment', 'recruiting', 'running', 'completed', 'cancelled')),
    target_testers integer not null default 15 check (target_testers = 15),
    minimum_testers integer not null default 12 check (minimum_testers = 12),
    duration_days integer not null default 14 check (duration_days = 14),
    price_usdt numeric(20,6) not null default 16 check (price_usdt = 16),
    reward_usdt numeric(20,6) not null default 1 check (reward_usdt = 1),
    created_at timestamptz not null default now(),
    foreign key (app_id, owner_id) references public.apps(id, owner_id),
    unique (id, owner_id)
);
create index tests_app_idx on public.tests(app_id);
create index tests_owner_idx on public.tests(owner_id);
create index tests_status_idx on public.tests(status);

-- El enlace cerrado no forma parte del catalogo visible.
create table public.test_links (
    test_id uuid primary key references public.tests(id) on delete cascade,
    opt_in_url text not null constraint test_links_google_play_url check (
        char_length(opt_in_url) between 25 and 2048
        and starts_with(opt_in_url, 'https://play.google.com/')
        and opt_in_url !~ '[[:space:][:cntrl:]]'
        and strpos(opt_in_url, chr(92)) = 0
    ),
    updated_at timestamptz not null default now()
);

create table public.test_assignments (
    id uuid primary key default gen_random_uuid(),
    test_id uuid not null,
    developer_id uuid not null,
    tester_id uuid not null references public.profiles(id),
    status text not null default 'reserved'
        check (status in ('reserved', 'active', 'submitted', 'approved', 'rejected', 'abandoned', 'cancelled')),
    enrolled_at timestamptz,
    -- Los dias se calculan en UTC para el prototipo.
    enrolled_on date generated always as ((enrolled_at at time zone 'UTC')::date) stored,
    submitted_at timestamptz,
    approved_at timestamptz,
    developer_accepted_at timestamptz,
    objection_resolved_at timestamptz,
    ended_at timestamptz,
    end_reason text check (end_reason in ('tester', 'developer', 'platform')),
    created_at timestamptz not null default now(),
    foreign key (test_id, developer_id) references public.tests(id, owner_id),
    check (tester_id <> developer_id),
    check (status not in ('active', 'submitted', 'approved') or enrolled_at is not null),
    check (status not in ('submitted', 'approved') or
        (submitted_at is not null and enrolled_at is not null
         and submitted_at >= enrolled_at + interval '336 hours')),
    check (status <> 'approved' or (
        approved_at is not null and approved_at >= submitted_at and (
            approved_at >= submitted_at + interval '72 hours'
            or (developer_accepted_at is not null and developer_accepted_at between submitted_at and approved_at)
            or (objection_resolved_at is not null and objection_resolved_at between submitted_at and approved_at)
        )
    )),
    check (status not in ('abandoned', 'cancelled', 'rejected') or
        (ended_at is not null and end_reason is not null)),
    unique (test_id, tester_id),
    unique (id, tester_id),
    unique (id, enrolled_on)
);
create index assignments_tester_idx on public.test_assignments(tester_id, status);
create index assignments_developer_idx on public.test_assignments(developer_id, status);
create index assignments_test_idx on public.test_assignments(test_id, status);

-- Un registro por dia de prueba. El servidor decide si la evidencia es valida.
create table public.check_ins (
    id uuid primary key default gen_random_uuid(),
    assignment_id uuid not null,
    enrolled_on date not null,
    activity_date date not null,
    session_seconds integer not null check (session_seconds >= 0),
    screenshot_path text unique,
    status text not null default 'pending'
        check (status in ('pending', 'accepted', 'rejected')),
    validated_at timestamptz,
    created_at timestamptz not null default now(),
    foreign key (assignment_id, enrolled_on) references public.test_assignments(id, enrolled_on),
    check (activity_date >= enrolled_on and activity_date < enrolled_on + 14),
    check (status <> 'accepted' or (session_seconds >= 60 and validated_at is not null)),
    check (screenshot_path is null or (
        char_length(screenshot_path) <= 1024
        and screenshot_path like assignment_id::text || '/%'
    )),
    unique (assignment_id, activity_date)
);

create table public.feedback (
    id uuid primary key default gen_random_uuid(),
    assignment_id uuid not null references public.test_assignments(id),
    kind text not null check (kind in ('intermediate', 'final')),
    body text not null check (char_length(btrim(body)) between 1 and 6000),
    created_at timestamptz not null default now(),
    unique (assignment_id, kind)
);

-- Libro mayor: el saldo es la suma de los movimientos, nunca un valor editable.
-- En Etapa A solo se acredita una recompensa validada. Los retiros, reversos
-- y sus reservas se incorporaran con la migracion de pagos en Etapa D.
create table public.balance_movements (
    id uuid primary key default gen_random_uuid(),
    profile_id uuid not null references public.profiles(id),
    assignment_id uuid not null,
    kind text not null default 'reward' check (kind = 'reward'),
    amount_usdt numeric(20,6) not null check (amount_usdt = 1),
    created_at timestamptz not null default now(),
    foreign key (assignment_id, profile_id) references public.test_assignments(id, tester_id),
    unique (assignment_id)
);
create index balance_profile_idx on public.balance_movements(profile_id, created_at);

-- Evitar escrituras por defecto de la Data API. Los cambios de estado,
-- evidencias y datos financieros pasan por endpoints del servidor.
alter table public.profiles enable row level security;
alter table public.apps enable row level security;
alter table public.tests enable row level security;
alter table public.test_links enable row level security;
alter table public.test_assignments enable row level security;
alter table public.check_ins enable row level security;
alter table public.feedback enable row level security;
alter table public.balance_movements enable row level security;

revoke all on table public.profiles, public.apps, public.tests, public.test_links,
    public.test_assignments, public.check_ins, public.feedback, public.balance_movements
    from public, anon, authenticated, service_role;
grant select on table public.profiles, public.apps, public.tests, public.test_links,
    public.test_assignments, public.check_ins, public.feedback, public.balance_movements
    to authenticated;
grant select, insert, update, delete on table public.profiles, public.apps, public.tests,
    public.test_links, public.test_assignments, public.check_ins, public.feedback to service_role;
grant select, insert on table public.balance_movements to service_role;

-- Funciones de lectura acotadas para evitar recursion entre politicas RLS.
create function testbridge_private.current_profile_id()
returns uuid language sql stable security definer set search_path = ''
as $$
    select id from public.profiles where auth_user_id = (select auth.uid())
$$;

create function testbridge_private.can_participate()
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (
        select 1 from public.profiles
        where auth_user_id = (select auth.uid()) and status = 'active'
          and adult_confirmed_at is not null
    )
$$;

create function testbridge_private.is_approved_app(target uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.apps where id = target and status = 'approved')
$$;

revoke all on function testbridge_private.current_profile_id(),
    testbridge_private.can_participate(), testbridge_private.is_approved_app(uuid)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.current_profile_id(),
    testbridge_private.can_participate(), testbridge_private.is_approved_app(uuid) to authenticated;

create policy profiles_read_own on public.profiles for select to authenticated
    using (auth_user_id = (select auth.uid()));

create policy apps_read on public.apps for select to authenticated
    using (
        owner_id = (select testbridge_private.current_profile_id())
        or (status = 'approved' and (select testbridge_private.can_participate()))
        or exists (
            select 1 from public.tests t
            join public.test_assignments ta on ta.test_id = t.id
            where t.app_id = apps.id and ta.tester_id = (select testbridge_private.current_profile_id())
        )
    );

create policy tests_read on public.tests for select to authenticated
    using (
        owner_id = (select testbridge_private.current_profile_id())
        or (status in ('recruiting', 'running') and (select testbridge_private.can_participate())
            and testbridge_private.is_approved_app(app_id))
        or exists (
            select 1 from public.test_assignments ta
            where ta.test_id = tests.id and ta.tester_id = (select testbridge_private.current_profile_id())
        )
    );

create policy assignments_read_participants on public.test_assignments for select to authenticated
    using (tester_id = (select testbridge_private.current_profile_id())
        or developer_id = (select testbridge_private.current_profile_id()));

create policy test_links_read_participants on public.test_links for select to authenticated
    using (
        exists (
            select 1 from public.tests t
            where t.id = test_links.test_id and t.owner_id = (select testbridge_private.current_profile_id())
        )
        or ((select testbridge_private.can_participate()) and exists (
            select 1 from public.test_assignments ta
            join public.tests t on t.id = ta.test_id
            where t.status in ('recruiting', 'running') and ta.test_id = test_links.test_id and ta.tester_id = (select testbridge_private.current_profile_id())
              and ta.status in ('reserved', 'active', 'submitted')
        ))
    );

-- Las capturas son privadas para el tester y el administrador, no se exponen
-- al desarrollador. Su panel puede recibir progreso agregado del servidor.
create policy check_ins_read_own on public.check_ins for select to authenticated
    using (exists (
        select 1 from public.test_assignments ta
        where ta.id = check_ins.assignment_id and ta.tester_id = (select testbridge_private.current_profile_id())
    ));

create policy feedback_read_participants on public.feedback for select to authenticated
    using (exists (
        select 1 from public.test_assignments ta
        where ta.id = feedback.assignment_id and (
            ta.tester_id = (select testbridge_private.current_profile_id())
            or ta.developer_id = (select testbridge_private.current_profile_id())
        )
    ));

create policy balance_read_own on public.balance_movements for select to authenticated
    using (profile_id = (select testbridge_private.current_profile_id()));

-- Alta de identidad sin confiar en roles, edad o nivel enviados por el cliente.
create function testbridge_private.create_profile()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
    insert into public.profiles (auth_user_id) values (new.id)
    on conflict (auth_user_id) do nothing;
    return new;
end
$$;
revoke all on function testbridge_private.create_profile() from public, anon, authenticated, service_role;
create trigger testbridge_create_profile
    after insert on auth.users for each row execute function testbridge_private.create_profile();
insert into public.profiles (auth_user_id)
select id from auth.users on conflict (auth_user_id) do nothing;

-- Defensa adicional: no basta el estado approved; la recompensa requiere
-- los requisitos estructurales acordados, aunque la autenticidad y la
-- continuidad de la inscripcion se validan fuera de esta migracion.
create function testbridge_private.validate_reward()
returns trigger language plpgsql set search_path = ''
as $$
declare
    assignment_status text;
    assignment_approved_at timestamptz;
    valid_days integer;
    capture_days integer;
    feedback_count integer;
begin
    select a.status, a.approved_at into assignment_status, assignment_approved_at
      from public.test_assignments a
      where a.id = new.assignment_id and a.tester_id = new.profile_id
      for update;
    if not found or assignment_status <> 'approved'
       or assignment_approved_at is null or assignment_approved_at > now() then
        raise exception 'Assignment must be approved before reward' using errcode = '23514';
    end if;
    select count(*), count(*) filter (where screenshot_path is not null)
      into valid_days, capture_days
      from public.check_ins where assignment_id = new.assignment_id and status = 'accepted';
    select count(*) into feedback_count from public.feedback where assignment_id = new.assignment_id;
    if valid_days < 12 or capture_days < 2 or feedback_count <> 2 then
        raise exception 'Assignment requirements not fulfilled' using errcode = '23514';
    end if;
    return new;
end
$$;
revoke all on function testbridge_private.validate_reward() from public, anon, authenticated, service_role;
create trigger balance_validate_reward before insert on public.balance_movements
    for each row execute function testbridge_private.validate_reward();

create function testbridge_private.reject_ledger_mutation()
returns trigger language plpgsql set search_path = ''
as $$
begin
    raise exception 'Balance movements are append-only' using errcode = '55000';
    return null;
end
$$;
revoke all on function testbridge_private.reject_ledger_mutation() from public, anon, authenticated, service_role;
create trigger balance_no_update_delete before update or delete on public.balance_movements
    for each row execute function testbridge_private.reject_ledger_mutation();
create trigger balance_no_truncate before truncate on public.balance_movements
    for each statement execute function testbridge_private.reject_ledger_mutation();

-- Bucket privado: sin permisos para clientes en storage.objects.
-- En Etapa B el servidor autorizara subida/lectura por cada asignacion.
insert into storage.buckets (id, name, public)
values ('testbridge-screenshots', 'testbridge-screenshots', false);

commit;
