-- Ejecutar como administrador en una instancia LOCAL de Supabase con
-- la migracion aplicada: psql -v ON_ERROR_STOP=1 -f supabase/tests/security_smoke.sql
-- Todas las filas de prueba se revierten al terminar.
begin;

insert into auth.users (id, email) values
    ('10000000-0000-0000-0000-000000000001', 'developer@example.invalid'),
    ('10000000-0000-0000-0000-000000000002', 'tester@example.invalid'),
    ('10000000-0000-0000-0000-000000000003', 'other@example.invalid');
update public.profiles set adult_confirmed_at = now()
    where auth_user_id in (
        '10000000-0000-0000-0000-000000000001',
        '10000000-0000-0000-0000-000000000002',
        '10000000-0000-0000-0000-000000000003'
    );

insert into public.apps(id, owner_id, name, package_name, status)
select '20000000-0000-0000-0000-000000000001', id, 'Fixture App', 'example.fixture', 'approved'
from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000001';

insert into public.tests(id, app_id, owner_id, status)
select '30000000-0000-0000-0000-000000000001', id, owner_id, 'running'
from public.apps where id = '20000000-0000-0000-0000-000000000001';

insert into public.test_links(test_id, opt_in_url)
values ('30000000-0000-0000-0000-000000000001', 'https://play.google.com/apps/testing/example.fixture');

-- Los enlaces y los identificadores se validan tambien al editar,
-- aunque la escritura venga del servidor.
set local role service_role;
do $$
declare
    invalid_value text;
    failed_constraint text;
begin
    foreach invalid_value in array array[
        'javascript:alert(1)',
        'http://play.google.com/apps/testing/example.fixture',
        'https://play.google.com.evil.invalid/apps/testing/example.fixture',
        'https://play.google.com@evil.invalid/apps/testing/example.fixture',
        'https://play.google.com/' || chr(92) || 'evil.invalid',
        'https://play.google.com/apps/testing/' || chr(10) || 'example.fixture',
        'https://play.google.com/apps/testing/example fixture',
        'https://play.google.com/'
    ] loop
        begin
            update public.test_links set opt_in_url = invalid_value
            where test_id = '30000000-0000-0000-0000-000000000001';
            raise exception 'FAIL: invalid Google Play URL accepted: %', invalid_value;
        exception when check_violation then
            get stacked diagnostics failed_constraint = CONSTRAINT_NAME;
            if failed_constraint is distinct from 'test_links_google_play_url' then
                raise;
            end if;
        end;
    end loop;

    foreach invalid_value in array array[
        'invalid', 'com..app', 'com.3app', 'com-app.foo',
        'com.app with space', 'com.app/', ' com.app', 'com.app ',
        'com._app', 'com.app.'
    ] loop
        begin
            update public.apps set package_name = invalid_value
            where id = '20000000-0000-0000-0000-000000000001';
            raise exception 'FAIL: invalid package name accepted: %', invalid_value;
        exception when check_violation then
            get stacked diagnostics failed_constraint = CONSTRAINT_NAME;
            if failed_constraint is distinct from 'apps_package_name_format' then
                raise;
            end if;
        end;
    end loop;

    -- Las mayusculas, numeros tras la letra inicial y guiones bajos
    -- son validos en un applicationId de Android.
    update public.apps set package_name = 'com.Example_2.app'
    where id = '20000000-0000-0000-0000-000000000001';
    update public.apps set package_name = 'example.fixture'
    where id = '20000000-0000-0000-0000-000000000001';
    update public.test_links set opt_in_url = 'https://play.google.com/apps/testing/example.fixture'
    where test_id = '30000000-0000-0000-0000-000000000001';
end $$;
reset role;

-- Nadie puede probar su propia app, ni por una insercion del servidor.
do $$
begin
    begin
        insert into public.test_assignments(test_id, developer_id, tester_id)
        select id, owner_id, owner_id
        from public.tests where id = '30000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: self testing accepted';
    exception when check_violation then null;
    end;
end $$;

insert into public.test_assignments(id, test_id, developer_id, tester_id, status,
    enrolled_at, submitted_at, approved_at)
select '40000000-0000-0000-0000-000000000001', t.id, t.owner_id, p.id, 'approved',
       now() - interval '20 days', now() - interval '5 days', now() - interval '1 day'
from public.tests t cross join public.profiles p
where t.id = '30000000-0000-0000-0000-000000000001'
  and p.auth_user_id = '10000000-0000-0000-0000-000000000002';

-- Sin evidencias no hay recompensa (aunque el estado sea approved).
do $$
begin
    begin
        insert into public.balance_movements(profile_id, assignment_id, amount_usdt)
        select tester_id, id, 1 from public.test_assignments
        where id = '40000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: reward without evidence';
    exception when check_violation then null;
    end;
end $$;

insert into public.check_ins(assignment_id, enrolled_on, activity_date,
    session_seconds, screenshot_path, status, validated_at)
select a.id, a.enrolled_on, a.enrolled_on + d.n, 60,
    case when d.n in (2, 8) then a.id::text || '/' || d.n::text || '.png' end,
    'accepted', now()
from public.test_assignments a cross join generate_series(0, 11) as d(n)
where a.id = '40000000-0000-0000-0000-000000000001';

insert into public.feedback(assignment_id, kind, worked, failed, improve) values
    ('40000000-0000-0000-0000-000000000001', 'intermediate', 'Bien', 'Nada', 'Nada'),
    ('40000000-0000-0000-0000-000000000001', 'final', 'Bien', 'Nada', 'Nada');

set local role service_role;
insert into public.balance_movements(profile_id, assignment_id, amount_usdt)
select tester_id, id, 1 from public.test_assignments
where id = '40000000-0000-0000-0000-000000000001';

do $$
begin
    begin
        insert into public.balance_movements(profile_id, assignment_id, amount_usdt)
        select tester_id, id, 1 from public.test_assignments
        where id = '40000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: duplicate reward accepted';
    exception when unique_violation then null;
    end;
    begin
        update public.balance_movements set amount_usdt = 1
        where assignment_id = '40000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: service role can update ledger';
    exception when insufficient_privilege then null;
    end;
    begin
        delete from public.balance_movements
        where assignment_id = '40000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: service role can delete ledger';
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;

-- Incluso el propietario SQL recibe un error al editar el libro mayor.
do $$
begin
    begin
        delete from public.balance_movements
        where assignment_id = '40000000-0000-0000-0000-000000000001';
        raise exception 'FAIL: immutable ledger trigger did not fire';
    exception when object_not_in_prerequisite_state then null;
    end;
end $$;

-- Un tercero puede ver el catalogo pero no enlaces, capturas ni saldos ajenos.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
    if (select count(*) from public.profiles) <> 1
       or not exists(select 1 from public.tests where id = '30000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.test_links where test_id = '30000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.test_assignments where id = '40000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.check_ins where assignment_id = '40000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.feedback where assignment_id = '40000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.balance_movements where assignment_id = '40000000-0000-0000-0000-000000000001')
    then raise exception 'FAIL: third party RLS'; end if;
    begin
        update public.profiles set adult_confirmed_at = now();
        raise exception 'FAIL: client can alter tester level';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into public.balance_movements(profile_id, assignment_id, amount_usdt)
        values (gen_random_uuid(), '40000000-0000-0000-0000-000000000001', 1);
        raise exception 'FAIL: client can insert ledger';
    exception when insufficient_privilege then null;
    end;
end $$;

-- El tester ve sus evidencias y su saldo, pero no el perfil del desarrollador.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
do $$
begin
    if (select count(*) from public.profiles) <> 1
       or (select count(*) from public.check_ins where assignment_id = '40000000-0000-0000-0000-000000000001') <> 12
       or (select count(*) from public.balance_movements where assignment_id = '40000000-0000-0000-0000-000000000001') <> 1
       or exists(select 1 from public.test_links where test_id = '30000000-0000-0000-0000-000000000001')
    then raise exception 'FAIL: tester RLS'; end if;
end $$;

-- El desarrollador ve asignaciones, su enlace y feedback, pero no saldos
-- ni rutas de capturas del tester.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
do $$
begin
    if not exists(select 1 from public.test_assignments where id = '40000000-0000-0000-0000-000000000001')
       or not exists(select 1 from public.test_links where test_id = '30000000-0000-0000-0000-000000000001')
       or (select count(*) from public.feedback where assignment_id = '40000000-0000-0000-0000-000000000001') <> 2
       or exists(select 1 from public.check_ins where assignment_id = '40000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.balance_movements where assignment_id = '40000000-0000-0000-0000-000000000001')
    then raise exception 'FAIL: developer RLS'; end if;
end $$;
reset role;

-- Un tester activo SI puede ver su enlace, en una segunda prueba.
insert into public.tests(id, app_id, owner_id, status)
select '30000000-0000-0000-0000-000000000002', id, owner_id, 'running'
from public.apps where id = '20000000-0000-0000-0000-000000000001';
insert into public.test_links(test_id, opt_in_url)
values ('30000000-0000-0000-0000-000000000002', 'https://play.google.com/apps/testing/example.fixture');
insert into public.test_assignments(id, test_id, developer_id, tester_id, status, enrolled_at)
select '40000000-0000-0000-0000-000000000002', t.id, t.owner_id, p.id, 'active', now()
from public.tests t cross join public.profiles p
where t.id = '30000000-0000-0000-0000-000000000002'
  and p.auth_user_id = '10000000-0000-0000-0000-000000000002';

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000002', true);
do $$
begin
    if not exists(select 1 from public.test_links where test_id = '30000000-0000-0000-0000-000000000002')
    then raise exception 'FAIL: active tester cannot see link'; end if;
end $$;
reset role;

-- Cada usuario confirma solo su propia mayoria de edad.
insert into auth.users (id, email) values
    ('10000000-0000-0000-0000-000000000004', 'unconfirmed@example.invalid'),
    ('10000000-0000-0000-0000-000000000005', 'untouched@example.invalid'),
    ('10000000-0000-0000-0000-000000000006', 'suspended@example.invalid');
update public.profiles set status = 'suspended'
    where auth_user_id = '10000000-0000-0000-0000-000000000006';
update public.profiles set adult_confirmed_at = '2026-01-01 00:00:00+00'
    where auth_user_id = '10000000-0000-0000-0000-000000000003';

set local role anon;
do $$
begin
    begin
        perform public.confirm_adult();
        raise exception 'FAIL: anonymous can confirm age';
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000004', true);
do $$
begin
    if exists(select 1 from public.apps) then raise exception 'FAIL: catalog visible before age confirmation'; end if;
    perform public.confirm_adult();
    if not exists(select 1 from public.profiles where adult_confirmed_at is not null)
       or not exists(select 1 from public.apps)
    then raise exception 'FAIL: age confirmation not applied'; end if;
end $$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
select public.confirm_adult();
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000006', true);
do $$
begin
    begin
        perform public.confirm_adult();
        raise exception 'FAIL: suspended profile can confirm age';
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;

do $$
begin
    if exists(select 1 from public.profiles where adult_confirmed_at is not null and auth_user_id in (
           '10000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000006'))
    then raise exception 'FAIL: age confirmed for another profile'; end if;
    if (select adult_confirmed_at from public.profiles
        where auth_user_id = '10000000-0000-0000-0000-000000000003') <> '2026-01-01 00:00:00+00'
    then raise exception 'FAIL: first confirmation date overwritten'; end if;
end $$;

-- Publicar una app: datos validos, icono propio y revision obligatoria.
-- Usuario 3: desarrollador. Usuario 4: tercero. 5: sin edad confirmada.
select set_config('testbridge.dev', (select id::text from public.profiles
    where auth_user_id = '10000000-0000-0000-0000-000000000003'), true);
select set_config('testbridge.icon', current_setting('testbridge.dev')
    || '/50000000-0000-0000-0000-000000000001.png', true);

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000004', true);
do $$
begin
    begin
        insert into storage.objects(bucket_id, name)
        values ('testbridge-app-icons', current_setting('testbridge.icon'));
        raise exception 'FAIL: icon uploaded to another folder';
    exception when insufficient_privilege then null;
    end;
end $$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000005', true);
do $$
begin
    begin
        insert into storage.objects(bucket_id, name) select 'testbridge-app-icons',
            id::text || '/50000000-0000-0000-0000-000000000002.png' from public.profiles;
        raise exception 'FAIL: unconfirmed profile can upload';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.submit_app('App', 'example.pending', 'Texto',
            'https://play.google.com/apps/testing/example.pending', current_setting('testbridge.icon'));
        raise exception 'FAIL: unconfirmed profile can submit';
    exception when insufficient_privilege then null;
    end;
end $$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
insert into storage.objects(bucket_id, name)
values ('testbridge-app-icons', current_setting('testbridge.icon'));
do $$
declare
    icon text := current_setting('testbridge.icon');
    good text := 'https://play.google.com/apps/testing/example.pending';
    c record;
begin
    begin
        insert into storage.objects(bucket_id, name)
        values ('testbridge-screenshots', icon);
        raise exception 'FAIL: client can write to screenshots';
    exception when insufficient_privilege then null;
    end;
    for c in select * from (values
        ('invalid_data', '  ', 'example.pending', 'Texto', good, icon),
        ('invalid_data', 'App', 'example.pending', ' ', good, icon),
        ('link_mismatch', 'App', 'example.pending', 'Texto', 'https://play.google.com/apps/testing/example.pending2', icon),
        ('link_mismatch', 'App', 'example.pending', 'Texto', 'https://evil.invalid/apps/testing/example.pending', icon),
        ('icon_missing', 'App', 'example.pending', 'Texto', good, null),
        ('icon_missing', 'App', 'example.pending', 'Texto', good, 'otro/50000000-0000-0000-0000-000000000001.png')
    ) as v(expected, app_name, package, description, link, icon) loop
        begin
            perform public.submit_app(c.app_name, c.package, c.description, c.link, c.icon);
            raise exception 'FAIL: accepted invalid submission (%)', c.expected;
        exception when invalid_parameter_value then
            if sqlerrm <> c.expected then raise; end if;
        end;
    end loop;
    begin
        perform public.submit_app('App', 'invalido', 'Texto',
            'https://play.google.com/apps/testing/invalido', icon);
        raise exception 'FAIL: invalid package submitted';
    exception when check_violation then null;
    end;

    perform public.submit_app(' App ', 'example.pending', 'Texto', good || '?hl=es', icon);
    if not exists(select 1 from public.apps a join public.tests t on t.app_id = a.id
            join public.test_links l on l.test_id = t.id
            where a.package_name = 'example.pending' and a.name = 'App' and a.status = 'pending_review'
              and a.icon_path = icon and t.status = 'pending_payment' and l.opt_in_url = good)
    then raise exception 'FAIL: submission incomplete'; end if;
    begin
        perform public.submit_app('App', 'example.pending', 'Texto', good, icon);
        raise exception 'FAIL: duplicate submission accepted';
    exception when unique_violation then
        if sqlerrm <> 'app_duplicate' then raise; end if;
    end;
end $$;

-- Un tercero no ve la app ni su icono hasta que se aprueba.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000004', true);
do $$
begin
    if exists(select 1 from public.apps where package_name = 'example.pending')
       or exists(select 1 from storage.objects where name = current_setting('testbridge.icon'))
    then raise exception 'FAIL: pending app visible to third party'; end if;
end $$;
reset role;
update public.apps set status = 'approved' where package_name = 'example.pending';
set local role authenticated;
do $$
begin
    if not exists(select 1 from public.apps where package_name = 'example.pending')
       or not exists(select 1 from storage.objects where name = current_setting('testbridge.icon'))
       or exists(select 1 from public.test_links l join public.tests t on t.id = l.test_id
                 join public.apps a on a.id = t.app_id where a.package_name = 'example.pending')
    then raise exception 'FAIL: approved app visibility'; end if;
end $$;
reset role;

do $$
begin
    if not exists(select 1 from storage.buckets where id = 'testbridge-screenshots' and not public)
       or not exists(select 1 from storage.buckets where id = 'testbridge-app-icons' and not public)
    then raise exception 'FAIL: buckets must be private'; end if;
    if (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where n.nspname = 'public' and c.relrowsecurity
          and c.relname in ('profiles','apps','tests','test_links','test_assignments','check_ins','feedback','balance_movements')) <> 8
    then raise exception 'FAIL: missing RLS'; end if;
end $$;

-- Permisos del bucket real, cupo de publicacion y limite de cargas secuenciales.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
declare
    icon text;
    pkg text;
    i integer;
    changed_rows integer;
begin
    begin
        update storage.objects set name = current_setting('testbridge.dev') || '/' || gen_random_uuid()::text || '.png'
        where bucket_id = 'testbridge-app-icons' and name = current_setting('testbridge.icon');
        get diagnostics changed_rows = row_count;
        if changed_rows <> 0 then raise exception 'FAIL: client can overwrite icon metadata'; end if;
    exception when insufficient_privilege then null;
    end;
    begin
        delete from storage.objects
        where bucket_id = 'testbridge-app-icons' and name = current_setting('testbridge.icon');
        get diagnostics changed_rows = row_count;
        if changed_rows <> 0 then raise exception 'FAIL: client can delete icon'; end if;
    exception when insufficient_privilege then null;
    end;
    if not exists(select 1 from storage.objects where bucket_id = 'testbridge-app-icons'
        and name = current_setting('testbridge.icon'))
    then raise exception 'FAIL: original icon missing'; end if;

    for i in 1..6 loop
        icon := current_setting('testbridge.dev') || '/' || gen_random_uuid()::text || '.png';
        pkg := 'example.limit' || i::text;
        insert into storage.objects(bucket_id, name) values ('testbridge-app-icons', icon);
        if i <= 5 then
            perform public.submit_app('App', pkg, 'Texto', 'https://play.google.com/apps/testing/' || pkg, icon);
        else
            begin
                perform public.submit_app('App', pkg, 'Texto', 'https://play.google.com/apps/testing/' || pkg, icon);
                raise exception 'FAIL: pending app quota exceeded';
            exception when invalid_parameter_value then
                if sqlerrm <> 'too_many_pending' then raise; end if;
            end;
        end if;
    end loop;
    -- Ya hay siete iconos de esta cuenta; se alcanza el limite secuencial.
    for i in 1..13 loop
        insert into storage.objects(bucket_id, name)
        values ('testbridge-app-icons', current_setting('testbridge.dev') || '/' || gen_random_uuid()::text || '.png');
    end loop;
    begin
        insert into storage.objects(bucket_id, name)
        values ('testbridge-app-icons', current_setting('testbridge.dev') || '/' || gen_random_uuid()::text || '.png');
        raise exception 'FAIL: sequential icon quota exceeded';
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;

set local role anon;
do $$
begin
    begin
        if exists(select 1 from storage.objects where bucket_id = 'testbridge-app-icons')
        then raise exception 'FAIL: anon can read icons'; end if;
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects(bucket_id, name)
        values ('testbridge-app-icons', current_setting('testbridge.dev') || '/' || gen_random_uuid()::text || '.png');
        raise exception 'FAIL: anon can upload icon';
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;

-- Tomar y empezar pruebas. Usuario 7: desarrollador con 7 pruebas; 8 y 9: testers.
insert into auth.users (id, email)
select ('10000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'user' || n || '@example.invalid' from generate_series(7, 9) n;
update public.profiles set adult_confirmed_at = now() where auth_user_id in (
    '10000000-0000-0000-0000-000000000007', '10000000-0000-0000-0000-000000000008',
    '10000000-0000-0000-0000-000000000009');
insert into public.apps(id, owner_id, name, package_name, status)
select '60000000-0000-0000-0000-000000000001', id, 'Open', 'example.open', 'approved'
from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000007';
insert into public.tests(id, app_id, owner_id, status)
select ('70000000-0000-0000-0000-00000000000' || n)::uuid, a.id, a.owner_id,
       case when n = 7 then 'pending_payment' else 'recruiting' end
from public.apps a cross join generate_series(1, 7) n
where a.id = '60000000-0000-0000-0000-000000000001';
insert into public.test_links(test_id, opt_in_url)
select id, 'https://play.google.com/apps/testing/example.open'
from public.tests where app_id = '60000000-0000-0000-0000-000000000001';

create function pg_temp.expect_error(command text, expected text) returns void language plpgsql as $$
begin
    begin
        execute command;
    exception when others then
        if sqlerrm <> expected then raise; end if;
        return;
    end;
    raise exception 'FAIL: expected % from %', expected, command;
end $$;
grant execute on function pg_temp.expect_error(text, text) to anon, authenticated;

set local role anon;
select pg_temp.expect_error('select public.' || f, 'permission denied for function ' || split_part(f, '(', 1))
from unnest(array['list_open_tests()', 'my_tests()',
    'take_test(''70000000-0000-0000-0000-000000000001'')',
    'start_test(''70000000-0000-0000-0000-000000000001'')']) f;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000005', true);
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000001'')', 'profile_not_allowed');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000001'')', 'test_unavailable');
do $$
begin
    if exists(select 1 from public.list_open_tests() where package_name = 'example.open')
    then raise exception 'FAIL: own test offered'; end if;
end $$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000008', true);
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000007'')', 'test_unavailable');
select pg_temp.expect_error('select public.start_test(''70000000-0000-0000-0000-000000000001'')', 'test_unavailable');
do $$
begin
    if (select count(*) from public.list_open_tests() where package_name = 'example.open' and free_places = 15) <> 6
       or exists(select 1 from public.test_links where test_id = '70000000-0000-0000-0000-000000000001')
    then raise exception 'FAIL: open tests list'; end if;
    -- Repetir el pedido no ocupa otro lugar.
    perform public.take_test('70000000-0000-0000-0000-000000000001');
    perform public.take_test('70000000-0000-0000-0000-000000000001');
    if (select count(*) from public.my_tests() where status = 'reserved' and day_number is null
            and opt_in_url is not null and reserved_until = now() + interval '24 hours') <> 1
       or exists(select 1 from public.list_open_tests() where test_id = '70000000-0000-0000-0000-000000000001')
    then raise exception 'FAIL: reservation'; end if;
    for i in 2..5 loop
        perform public.take_test(('70000000-0000-0000-0000-00000000000' || i)::uuid);
    end loop;
end $$;
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000006'')', 'limit_reached');
reset role;

-- Si una app deja de estar aprobada, no debe revelarse el enlace ni
-- permitirse iniciar una reserva existente, aun si su test sigue abierto.
update public.apps set status = 'archived' where id = '60000000-0000-0000-0000-000000000001';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000008', true);
select pg_temp.expect_error('select public.start_test(''70000000-0000-0000-0000-000000000001'')', 'test_unavailable');
do $$
begin
    if exists(select 1 from public.test_links where test_id = '70000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.list_open_tests() where package_name = 'example.open')
       or exists(select 1 from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000001'
                 and opt_in_url is not null)
    then raise exception 'FAIL: unapproved app accessible'; end if;
end $$;
reset role;
update public.apps set status = 'approved' where id = '60000000-0000-0000-0000-000000000001';

-- Al vencer, el lugar se libera, el enlace se oculta y se puede volver a tomar.
update public.test_assignments set reserved_until = now() - interval '1 second'
where test_id = '70000000-0000-0000-0000-000000000001';
set local role authenticated;
select pg_temp.expect_error('select public.start_test(''70000000-0000-0000-0000-000000000001'')', 'reservation_expired');
do $$
begin
    if exists(select 1 from public.test_links where test_id = '70000000-0000-0000-0000-000000000001')
       or (select count(*) from public.my_tests()) <> 4
       or not exists(select 1 from public.list_open_tests()
                     where test_id = '70000000-0000-0000-0000-000000000001' and free_places = 15)
    then raise exception 'FAIL: expired reservation'; end if;
    perform public.take_test('70000000-0000-0000-0000-000000000001');
    perform public.start_test('70000000-0000-0000-0000-000000000001');
    perform public.start_test('70000000-0000-0000-0000-000000000001');
    if not exists(select 1 from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000001'
                  and status = 'active' and day_number = 1)
       or (select status from public.tests where id = '70000000-0000-0000-0000-000000000001') <> 'running'
    then raise exception 'FAIL: test not started'; end if;
end $$;
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000001'')', 'already_taken');
reset role;

-- Repetir "empezar" otro dia no reinicia la cuenta.
update public.test_assignments set enrolled_at = now() - interval '3 days'
where test_id = '70000000-0000-0000-0000-000000000001';
set local role authenticated;
do $$
begin
    perform public.start_test('70000000-0000-0000-0000-000000000001');
    if (select day_number from public.my_tests() where status = 'active') <> 4
    then raise exception 'FAIL: start date changed'; end if;
end $$;
reset role;

-- Con 15 lugares ocupados no entra nadie mas; una reserva vencida deja lugar.
insert into auth.users (id, email)
select ('10000000-0000-0000-0000-0000000001' || lpad(n::text, 2, '0'))::uuid,
       'filler' || n || '@example.invalid' from generate_series(1, 14) n;
insert into public.test_assignments(test_id, developer_id, tester_id)
select t.id, t.owner_id, p.id from public.tests t cross join public.profiles p
join auth.users u on u.id = p.auth_user_id
    and u.id in (select ('10000000-0000-0000-0000-0000000001' || lpad(n::text, 2, '0'))::uuid
                 from generate_series(1, 14) n)
where t.id = '70000000-0000-0000-0000-000000000001';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error('select public.take_test(''70000000-0000-0000-0000-000000000001'')', 'test_full');
do $$
begin
    if exists(select 1 from public.list_open_tests() where test_id = '70000000-0000-0000-0000-000000000001')
       or exists(select 1 from public.my_tests())
    then raise exception 'FAIL: full test offered'; end if;
end $$;
reset role;
update public.test_assignments set reserved_until = now()
where test_id = '70000000-0000-0000-0000-000000000001'
  and tester_id = (select id from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000101');
set local role authenticated;
select public.take_test('70000000-0000-0000-0000-000000000001');
reset role;

-- Actividad diaria. Usuario 8: prueba 1 activa desde hace 3 dias, prueba 2 reservada.
select set_config('testbridge.daily_tester', id::text, true)
from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000008';
update public.test_assignments set status = 'active', enrolled_at = now() - interval '14 days'
where test_id = '70000000-0000-0000-0000-000000000003'
  and tester_id = (select id from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000008');
update public.tests set status = 'running' where id in (
    '70000000-0000-0000-0000-000000000003', '70000000-0000-0000-0000-000000000004');
update public.test_assignments set status = 'active', enrolled_at = now()
where test_id = '70000000-0000-0000-0000-000000000004'
  and tester_id = (select id from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000008');

set local role anon;
select pg_temp.expect_error('select public.' || f, 'permission denied for function ' || split_part(f, '(', 1))
from unnest(array['finish_session()', 'start_session(''70000000-0000-0000-0000-000000000001'')']) f;
reset role;

-- Otro tester no puede abrir una sesion de una prueba ajena.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error('select public.start_session(''70000000-0000-0000-0000-000000000004'')', 'test_unavailable');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000008', true);
select pg_temp.expect_error('select public.start_session(''70000000-0000-0000-0000-000000000002'')', 'test_unavailable');
select pg_temp.expect_error('select public.start_session(''70000000-0000-0000-0000-000000000003'')', 'test_over');
select pg_temp.expect_error('select * from public.test_sessions', 'permission denied for table test_sessions');
select pg_temp.expect_error('insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds)
    values (gen_random_uuid(), current_date, current_date, 60)', 'permission denied for table check_ins');
do $$
begin
    if public.finish_session() <> 'none' then raise exception 'FAIL: finished without session'; end if;
    -- Abrir otra prueba reemplaza la sesion: nunca hay dos a la vez.
    perform public.start_session('70000000-0000-0000-0000-000000000004');
    perform public.start_session('70000000-0000-0000-0000-000000000001');
end $$;
reset role;
do $$
begin
    if (select count(*) from public.test_sessions where tester_id = current_setting('testbridge.daily_tester')::uuid) <> 1 then raise exception 'FAIL: simultaneous sessions'; end if;
end $$;
-- Una app que pierde la aprobacion no puede acreditar una sesion abierta.
update public.apps set status = 'archived' where id = '60000000-0000-0000-0000-000000000001';
update public.test_sessions set started_at = now() - interval '120 seconds' where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'none' then raise exception 'FAIL: unapproved app session recorded'; end if;
    if public.finish_session() <> 'none' then raise exception 'FAIL: revoked session not consumed'; end if;
end $$;
reset role;
do $$
begin
    if exists(select 1 from public.check_ins c join public.test_assignments ta on ta.id = c.assignment_id
              where ta.tester_id = current_setting('testbridge.daily_tester')::uuid)
    then raise exception 'FAIL: unapproved app wrote check-in'; end if;
end $$;
update public.apps set status = 'approved' where id = '60000000-0000-0000-0000-000000000001';
set local role authenticated;
select public.start_session('70000000-0000-0000-0000-000000000004');
reset role;
update public.test_sessions set started_at = least(now() - interval '60 seconds',
                         (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC') - interval '1 microsecond') where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'expired' then raise exception 'FAIL: pre-enrollment session'; end if;
end $$;
select public.start_session('70000000-0000-0000-0000-000000000001');
reset role;
update public.test_sessions set started_at = now() - interval '59 seconds' where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'short' or public.finish_session() <> 'none'
       or exists(select 1 from public.my_tests() where done_today or completed_days > 0)
    then raise exception 'FAIL: short session'; end if;
    perform public.start_session('70000000-0000-0000-0000-000000000001');
end $$;
reset role;
update public.test_sessions set started_at = now() - interval '25 hours' where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'expired' then raise exception 'FAIL: old session accepted'; end if;
    perform public.start_session('70000000-0000-0000-0000-000000000001');
end $$;
reset role;
-- Empezo antes de la medianoche UTC: cuenta para ese dia y no para hoy.
update public.test_sessions
set started_at = least(now() - interval '60 seconds',
                         (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC') - interval '1 microsecond')
where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'recorded' then raise exception 'FAIL: session not recorded'; end if;
    -- En otra instruccion, para que la consulta vea lo que se acaba de guardar.
    if not exists(select 1 from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000001'
                     and completed_days = 1 and not done_today and not is_over)
    then raise exception 'FAIL: session across midnight'; end if;
    perform public.start_session('70000000-0000-0000-0000-000000000001');
end $$;
reset role;
-- Si el dia ya estaba registrado, no se duplica.
update public.test_sessions
set started_at = least(now() - interval '60 seconds',
                         (date_trunc('day', now() at time zone 'UTC') at time zone 'UTC') - interval '1 microsecond')
where tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
do $$
begin
    if public.finish_session() <> 'already' then raise exception 'FAIL: duplicated day'; end if;
    if not exists(select 1 from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000003' and is_over)
       or exists(select 1 from public.my_tests() where next_day_at <= now() or next_day_at > now() + interval '24 hours')
    then raise exception 'FAIL: test calendar'; end if;
end $$;
reset role;
insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds, status, validated_at)
select id, enrolled_on, (now() at time zone 'UTC')::date, 60, 'accepted', now() from public.test_assignments
where test_id = '70000000-0000-0000-0000-000000000001' and status = 'active';
set local role authenticated;
select pg_temp.expect_error('select public.start_session(''70000000-0000-0000-0000-000000000001'')', 'already_today');
do $$
begin
    if not exists(select 1 from public.my_tests() where completed_days = 2 and done_today)
    then raise exception 'FAIL: day not shown as done'; end if;
end $$;
reset role;

-- Capturas en dias sorpresa. Usuario 8 otra vez; prueba 1: dia de hoy ya registrado.
select set_config('testbridge.evidence_assignment', ta.id::text, true),
       set_config('testbridge.shot', ta.id::text || '/50000000-0000-0000-0000-000000000011.jpg', true)
from public.test_assignments ta
where ta.test_id = '70000000-0000-0000-0000-000000000001'
  and ta.tester_id = current_setting('testbridge.daily_tester')::uuid;

-- Empezar una prueba elige dos dias distintos, nunca el primero.
update public.test_assignments set reserved_until = now() + interval '1 hour'
where test_id = '70000000-0000-0000-0000-000000000002'
  and tester_id = current_setting('testbridge.daily_tester')::uuid;
set local role authenticated;
select public.start_test('70000000-0000-0000-0000-000000000002');
select pg_temp.expect_error('select * from public.evidence_requests', 'permission denied for table evidence_requests');
reset role;
do $$
begin
    if (select count(*) from public.evidence_requests r join public.test_assignments ta on ta.id = r.assignment_id
        where ta.test_id = '70000000-0000-0000-0000-000000000002'
          and ta.tester_id = current_setting('testbridge.daily_tester')::uuid
          and r.requested_on between ta.enrolled_on + 1 and ta.enrolled_on + 13) <> 2
    then raise exception 'FAIL: surprise days not chosen'; end if;
end $$;

-- Un pedido vencido se reemplaza; completar de nuevo no agrega dias de mas.
delete from public.evidence_requests where assignment_id = current_setting('testbridge.evidence_assignment')::uuid;
insert into public.evidence_requests(assignment_id, requested_on)
values (current_setting('testbridge.evidence_assignment')::uuid, (now() at time zone 'UTC')::date - 1);
select testbridge_private.ensure_evidence_days(current_setting('testbridge.evidence_assignment')::uuid);
select testbridge_private.ensure_evidence_days(current_setting('testbridge.evidence_assignment')::uuid);
do $$
begin
    if (select count(*) from public.evidence_requests
        where assignment_id = current_setting('testbridge.evidence_assignment')::uuid
          and requested_on >= (now() at time zone 'UTC')::date) <> 2
       or (select count(*) from public.evidence_requests
           where assignment_id = current_setting('testbridge.evidence_assignment')::uuid) <> 3
    then raise exception 'FAIL: missed day not replaced'; end if;
end $$;

-- Sin pedido para hoy no se aceptan capturas.
delete from public.evidence_requests where assignment_id = current_setting('testbridge.evidence_assignment')::uuid
    and requested_on >= (now() at time zone 'UTC')::date;
set local role authenticated;
select pg_temp.expect_error(format('insert into storage.objects(bucket_id, name) values (%L, %L)',
    'testbridge-screenshots', current_setting('testbridge.shot')),
    'new row violates row-level security policy for table "objects"');
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot')), 'evidence_closed');
reset role;
insert into public.evidence_requests(assignment_id, requested_on)
values (current_setting('testbridge.evidence_assignment')::uuid, (now() at time zone 'UTC')::date);

-- Un archivo subido otro dia no puede completar el pedido de hoy.
select set_config('testbridge.old_shot', current_setting('testbridge.evidence_assignment')
    || '/50000000-0000-0000-0000-000000000013.jpg', true);
insert into storage.objects(bucket_id, name, created_at)
values ('testbridge-screenshots', current_setting('testbridge.old_shot'), now() - interval '1 day');

set local role anon;
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot')),
    'permission denied for function submit_evidence');
reset role;

-- Ni otro tester ni el desarrollador pueden subirla o enviarla.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-0000000000' || u, true),
       pg_temp.expect_error(format('insert into storage.objects(bucket_id, name) values (%L, %L)',
           'testbridge-screenshots', current_setting('testbridge.shot')),
           'new row violates row-level security policy for table "objects"'),
       pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
           '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot')), 'evidence_closed')
from unnest(array['07', '09']) u;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000008', true);
do $$
begin
    if (select evidence_due from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000001') is not true
    then raise exception 'FAIL: evidence not requested'; end if;
end $$;
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot')), 'screenshot_missing');
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.old_shot')), 'screenshot_missing');
do $$
begin
    if testbridge_private.can_upload_screenshot(repeat('-', 36) || '/' || repeat('-', 36) || '.jpg')
    then raise exception 'FAIL: malformed path allowed'; end if;
end $$;
insert into storage.objects(bucket_id, name) values ('testbridge-screenshots', current_setting('testbridge.shot'));
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L, true, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot'), ' corto '), 'note_required');
-- Alternativa en una app que no aviso el bloqueo: queda para revisar.
select public.submit_evidence('70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot'),
    true, 'Recorri el menu y cambie el idioma.');
select pg_temp.expect_error(format('select public.submit_evidence(%L, %L)',
    '70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot')), 'evidence_closed');
do $$
begin
    if not exists(select 1 from public.my_tests() where test_id = '70000000-0000-0000-0000-000000000001'
                  and evidence_count = 1 and not evidence_due)
       or not exists(select 1 from public.check_ins where evidence_kind = 'alternative' and needs_review)
       or not exists(select 1 from storage.objects where name = current_setting('testbridge.shot'))
    then raise exception 'FAIL: evidence not saved'; end if;
end $$;
-- El desarrollador no ve la captura.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
do $$
begin
    if exists(select 1 from storage.objects where name = current_setting('testbridge.shot'))
    then raise exception 'FAIL: developer can see screenshot'; end if;
end $$;
-- Un tester ajeno y anon tampoco pueden leer la evidencia de otro.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
do $$
begin
    if exists(select 1 from storage.objects where name = current_setting('testbridge.shot'))
    then raise exception 'FAIL: other tester can read screenshot'; end if;
end $$;
reset role;
set local role anon;
do $$
begin
    begin
        if exists(select 1 from storage.objects where name = current_setting('testbridge.shot'))
        then raise exception 'FAIL: anon can read screenshot'; end if;
    exception when insufficient_privilege then null;
    end;
end $$;
reset role;
set local role authenticated;
-- Publicar avisando que la app bloquea las capturas.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select set_config('testbridge.icon', (select id::text from public.profiles)
    || '/50000000-0000-0000-0000-000000000012.png', true);
insert into storage.objects(bucket_id, name) values ('testbridge-app-icons', current_setting('testbridge.icon'));
select public.submit_app('App', 'example.secure', 'Texto',
    'https://play.google.com/apps/testing/example.secure', current_setting('testbridge.icon'), true);
do $$
begin
    if not exists(select 1 from public.apps where package_name = 'example.secure' and blocks_screenshots)
    then raise exception 'FAIL: screenshot block not saved'; end if;
end $$;
reset role;
-- Con el aviso del desarrollador, la alternativa no va a revision.
update public.apps set blocks_screenshots = true where id = '60000000-0000-0000-0000-000000000001';
update public.check_ins set screenshot_path = null, evidence_kind = null, evidence_note = null, needs_review = false
where assignment_id = current_setting('testbridge.evidence_assignment')::uuid and screenshot_path is not null;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000008', true);
select public.submit_evidence('70000000-0000-0000-0000-000000000001', current_setting('testbridge.shot'),
    true, 'Recorri el menu y cambie el idioma.');
do $$
begin
    if exists(select 1 from public.check_ins where needs_review)
    then raise exception 'FAIL: declared app sent to review'; end if;
end $$;
reset role;

-- Feedback. Usuario 9 en la prueba 5, con fechas corridas para simular el avance.
insert into public.test_assignments(id, test_id, developer_id, tester_id, status, enrolled_at)
select '80000000-0000-0000-0000-000000000001', t.id, t.owner_id, p.id, 'active', now() - interval '5 days'
from public.tests t cross join public.profiles p
where t.id = '70000000-0000-0000-0000-000000000005'
  and p.auth_user_id = '10000000-0000-0000-0000-000000000009';
update public.tests set status = 'running' where id = '70000000-0000-0000-0000-000000000005';
create function pg_temp.send(kind text, answer text) returns text language sql as $$
    select format('select public.submit_feedback(%L, %L, %L, %L, %L)',
        '70000000-0000-0000-0000-000000000005', kind, answer, 'Nada', 'Nada')
$$;
grant execute on function pg_temp.send(text, text) to anon, authenticated;
select set_config('testbridge.answer', 'El menu es claro y la app abre rapido en mi celular, sin cortes.', true);

set local role anon;
select pg_temp.expect_error(pg_temp.send('final', 'x'), 'permission denied for function submit_feedback');
select pg_temp.expect_error('select public.app_feedback(''60000000-0000-0000-0000-000000000001'')',
    'permission denied for function app_feedback');
reset role;
-- Dia 6: todavia no corresponde ninguno.
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error(pg_temp.send(k, current_setting('testbridge.answer')), 'feedback_closed')
from unnest(array['intermediate', 'final', 'otro']) k;
reset role;
-- Dia 7: se abre el intermedio, una sola vez.
update public.test_assignments set enrolled_at = now() - interval '6 days'
where id = '80000000-0000-0000-0000-000000000001';
set local role authenticated;
select pg_temp.expect_error(pg_temp.send('intermediate', 'Bien'), 'feedback_short');
select pg_temp.expect_error(pg_temp.send('intermediate', repeat('x', 1501)), 'feedback_short');
select pg_temp.expect_error(pg_temp.send('intermediate', null), 'feedback_short');
do $$
begin
    if not exists(select 1 from public.my_tests() where intermediate_open and not intermediate_sent and not final_open)
    then raise exception 'FAIL: intermediate not open'; end if;
    execute pg_temp.send('intermediate', current_setting('testbridge.answer'));
end $$;
select pg_temp.expect_error(pg_temp.send('intermediate', current_setting('testbridge.answer')), 'feedback_closed');
reset role;
-- 14 dias cumplidos pero sin los requisitos: no se puede enviar el final.
update public.test_assignments set enrolled_at = now() - interval '337 hours'
where id = '80000000-0000-0000-0000-000000000001';
insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds,
    screenshot_path, status, validated_at)
select id, enrolled_on, enrolled_on + n, 60,
    case when n in (1, 2) then id::text || '/' || n || '.jpg' end, 'accepted', now()
from public.test_assignments cross join generate_series(0, 10) n
where id = '80000000-0000-0000-0000-000000000001';
set local role authenticated;
select pg_temp.expect_error(pg_temp.send('final', current_setting('testbridge.answer')), 'requirements_missing');
reset role;
insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds, status, validated_at)
select id, enrolled_on, enrolled_on + 11, 60, 'accepted', now()
from public.test_assignments where id = '80000000-0000-0000-0000-000000000001';
set local role authenticated;
do $$
begin
    if not exists(select 1 from public.my_tests() where final_open and requirements_met and is_over)
    then raise exception 'FAIL: final not open'; end if;
    execute pg_temp.send('final', current_setting('testbridge.answer'));
end $$;
do $$
begin
    if not exists(select 1 from public.my_tests() where status = 'submitted' and not final_open)
       or exists(select 1 from public.app_feedback('60000000-0000-0000-0000-000000000001'))
       or exists(select 1 from public.balance_movements)
    then raise exception 'FAIL: final feedback'; end if;
end $$;
select pg_temp.expect_error(pg_temp.send('final', current_setting('testbridge.answer')), 'feedback_closed');
-- El desarrollador lee los dos, sin datos del tester. Otro desarrollador no.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
do $$
begin
    if (select count(*) from public.app_feedback('60000000-0000-0000-0000-000000000001')) <> 2
       or exists(select 1 from public.profiles p join public.test_assignments ta on ta.tester_id = p.id)
    then raise exception 'FAIL: developer feedback'; end if;
end $$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
    if exists(select 1 from public.app_feedback('60000000-0000-0000-0000-000000000001'))
    then raise exception 'FAIL: feedback leaked to another developer'; end if;
end $$;
reset role;
-- Sin el final a tiempo: no completada, no acepta envios y libera el lugar.
delete from public.feedback where assignment_id = '80000000-0000-0000-0000-000000000001' and kind = 'final';
delete from public.check_ins where assignment_id = '80000000-0000-0000-0000-000000000001';
update public.test_assignments set status = 'active', submitted_at = null, enrolled_at = now() - interval '408 hours'
where id = '80000000-0000-0000-0000-000000000001';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error(pg_temp.send('final', current_setting('testbridge.answer')), 'feedback_closed');
do $$
begin
    if not exists(select 1 from public.my_tests() where status = 'abandoned')
    then raise exception 'FAIL: overdue test still active'; end if;
end $$;
reset role;
do $$
begin
    if testbridge_private.taken_places('70000000-0000-0000-0000-000000000005') <> (
        select count(*) from public.test_assignments where test_id = '70000000-0000-0000-0000-000000000005'
          and id <> '80000000-0000-0000-0000-000000000001' and (status = 'active'
              or (status = 'reserved' and reserved_until > now())))
    then raise exception 'FAIL: overdue test keeps its place'; end if;
end $$;

-- Revision del desarrollador. Cinco pruebas terminadas del usuario 9, desarrollador 7.
delete from public.feedback where assignment_id = '80000000-0000-0000-0000-000000000001';
delete from public.test_assignments where id = '80000000-0000-0000-0000-000000000001';
insert into public.test_assignments(id, test_id, developer_id, tester_id, status, enrolled_at, submitted_at)
select ('90000000-0000-0000-0000-00000000000' || n)::uuid, t.id, t.owner_id, p.id, 'submitted',
       now() - interval '18 days', now() - interval '71 hours'
from generate_series(2, 6) n
join public.tests t on t.id = ('70000000-0000-0000-0000-00000000000' || n)::uuid
cross join public.profiles p where p.auth_user_id = '10000000-0000-0000-0000-000000000009';
-- Todas cumplen al enviar; la 3 esta marcada y en la 6 se invalida un dia despues.
update public.tests set status = 'running' where id in (
    '70000000-0000-0000-0000-000000000002', '70000000-0000-0000-0000-000000000006');
insert into public.check_ins(assignment_id, enrolled_on, activity_date, session_seconds,
                             screenshot_path, status, validated_at, needs_review)
select id, enrolled_on, enrolled_on + n, 60,
       case when n in (1, 2) then id::text || '/' || n || '.jpg' end,
       'accepted', now(), id = '90000000-0000-0000-0000-000000000003' and n = 1
from public.test_assignments cross join generate_series(0, 11) n
where id in (select ('90000000-0000-0000-0000-00000000000' || n)::uuid from generate_series(2, 6) n);
insert into public.feedback(assignment_id, kind, worked, failed, improve)
select id, k, 'Respuesta ficticia para la prueba de seguridad.', 'Nada', 'Prueba de feedback completo.'
from public.test_assignments cross join unnest(array['intermediate','final']) k
where id in (select ('90000000-0000-0000-0000-00000000000' || n)::uuid from generate_series(2, 6) n);
update public.check_ins set status = 'rejected'
where assignment_id = '90000000-0000-0000-0000-000000000006' and activity_date = enrolled_on;

set local role anon;
select pg_temp.expect_error('select public.' || f, 'permission denied for function ' || split_part(f, '(', 1))
from unnest(array['review_test(''90000000-0000-0000-0000-000000000002'', true)',
    'reply_objection(''70000000-0000-0000-0000-000000000002'', ''x'')',
    'app_testers(''60000000-0000-0000-0000-000000000001'')']) f;
reset role;
set local role authenticated;
-- Ni el tester ni otro desarrollador pueden revisar; nadie puede forzar el cierre.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-0000000000' || u, true),
       pg_temp.expect_error('select public.review_test(''90000000-0000-0000-0000-000000000002'', true)', 'review_closed')
from unnest(array['03', '09']) u;
select pg_temp.expect_error('select testbridge_private.close_assignments()', 'permission denied for function close_assignments');
select pg_temp.expect_error('insert into public.objections(assignment_id, reason, details)
    values (''90000000-0000-0000-0000-000000000002'', ''other'', repeat(''x'', 30))', 'permission denied for table objections');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
do $$
begin
    if exists(select 1 from public.app_testers('60000000-0000-0000-0000-000000000001'))
    then raise exception 'FAIL: tester can list testers'; end if;
end $$;
select pg_temp.expect_error('select public.reply_objection(''70000000-0000-0000-0000-000000000004'', ''Si use la app.'')', 'reply_closed');

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select public.review_test('90000000-0000-0000-0000-000000000002', true);
select public.review_test('90000000-0000-0000-0000-000000000003', true);
select pg_temp.expect_error(c, 'objection_incomplete') from unnest(array[
    'select public.review_test(''90000000-0000-0000-0000-000000000004'', false)',
    'select public.review_test(''90000000-0000-0000-0000-000000000004'', false, ''negativo'', repeat(''x'', 30))',
    'select public.review_test(''90000000-0000-0000-0000-000000000004'', false, ''other'', '' corto '')']) c;
select public.review_test('90000000-0000-0000-0000-000000000004', false, 'meaningless_feedback',
    'Las respuestas son letras al azar.');
select pg_temp.expect_error('select public.review_test(''90000000-0000-0000-0000-00000000000' || n || chr(39) || ', true)', 'review_closed')
from generate_series(2, 4) n;
do $$
begin
    if (select string_agg(status, ',' order by assignment_id) from public.app_testers('60000000-0000-0000-0000-000000000001')
        where assignment_id::text like '90000000-%') <> 'approved,submitted,submitted,submitted,submitted'
       or (select count(*) from public.app_testers('60000000-0000-0000-0000-000000000001') where can_review) <> 2
    then raise exception 'FAIL: developer review'; end if;
end $$;
-- El tester ve el motivo y responde una sola vez.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error('select public.reply_objection(''70000000-0000-0000-0000-000000000004'', ''no'')', 'reply_short');
select public.reply_objection('70000000-0000-0000-0000-000000000004', 'Si use la app, fue un error.');
select pg_temp.expect_error('select public.reply_objection(''70000000-0000-0000-0000-000000000004'', ''Otra respuesta.'')', 'reply_closed');
do $$
begin
    if not exists(select 1 from public.my_tests() where objection_reason = 'meaningless_feedback'
                  and objection_reply is not null and status = 'submitted')
    then raise exception 'FAIL: objection not visible to tester'; end if;
end $$;
-- Un tercero no ve la objecion.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
begin
    if exists(select 1 from public.objections) then raise exception 'FAIL: objection leaked'; end if;
end $$;
reset role;

-- El acceso privilegiado al avance tambien exige que la cuenta siga activa.
update public.profiles set status = 'suspended' where auth_user_id = '10000000-0000-0000-0000-000000000007';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
do $$
begin
    if exists(select 1 from public.app_testers('60000000-0000-0000-0000-000000000001'))
    then raise exception 'FAIL: suspended developer can list testers'; end if;
end $$;
reset role;
update public.profiles set status = 'active' where auth_user_id = '10000000-0000-0000-0000-000000000007';

-- A los 3 dias se aprueba solo lo que nadie objeto ni quedo marcado.
update public.test_assignments set submitted_at = now() - interval '72 hours'
where id::text like '90000000-%' and status = 'submitted' and developer_accepted_at is null;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select pg_temp.expect_error('select public.review_test(''90000000-0000-0000-0000-000000000005'', true)', 'review_closed');
reset role;
update public.test_assignments set submitted_at = now() - interval '73 hours', developer_accepted_at = null
where id = '90000000-0000-0000-0000-000000000003';
update public.test_assignments set enrolled_at = now() - interval '408 hours'
where test_id = '70000000-0000-0000-0000-000000000004'
  and tester_id = current_setting('testbridge.daily_tester')::uuid;
-- Un test cancelado no debe terminar como abandono imputable al tester.
update public.test_assignments set enrolled_at = now() - interval '408 hours'
where test_id = '70000000-0000-0000-0000-000000000003'
  and tester_id = current_setting('testbridge.daily_tester')::uuid;
update public.tests set status = 'cancelled' where id = '70000000-0000-0000-0000-000000000003';
select testbridge_private.close_assignments();
do $$
begin
    if (select string_agg(status, ',' order by id) from public.test_assignments where id::text like '90000000-%')
       <> 'approved,submitted,submitted,approved,submitted'
       or not exists(select 1 from public.test_assignments where test_id = '70000000-0000-0000-0000-000000000004'
                     and tester_id = current_setting('testbridge.daily_tester')::uuid
                     and status = 'abandoned' and end_reason = 'tester')
       or exists(select 1 from public.balance_movements where assignment_id::text like '90000000-%')
       or not exists(select 1 from public.test_assignments where test_id = '70000000-0000-0000-0000-000000000003'
                     and tester_id = current_setting('testbridge.daily_tester')::uuid and status = 'active')
    then raise exception 'FAIL: automatic closing'; end if;
end $$;

-- Panel de administracion. El usuario 3 administra; la 3 esta marcada, la 4 objetada
-- con respuesta y a la 6 le falta un dia valido.
insert into testbridge_private.admins(profile_id)
select id from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000003';
update public.profiles set adult_confirmed_at = coalesce(adult_confirmed_at, now())
where auth_user_id = '10000000-0000-0000-0000-000000000003';
insert into public.apps(id, owner_id, name, package_name)
select ('a0000000-0000-0000-0000-00000000000' || n)::uuid, p.id, 'App a revisar', 'com.fixture.review' || n
from public.profiles p cross join generate_series(1, 2) n
where p.auth_user_id = '10000000-0000-0000-0000-000000000007';
insert into public.tests(id, app_id, owner_id)
select replace(id::text, 'a0000000', 'b0000000')::uuid, id, owner_id from public.apps where id::text like 'a0000000-%';
insert into storage.objects(bucket_id, name)
values ('testbridge-screenshots', '90000000-0000-0000-0000-000000000004/1.jpg');

set local role anon;
select pg_temp.expect_error('select public.' || f, 'permission denied for function ' || split_part(f, '(', 1))
from unnest(array['is_admin()', 'admin_apps()', 'admin_cases()',
    'admin_decide_app(''a0000000-0000-0000-0000-000000000001'', true)',
    'admin_decide_test(''90000000-0000-0000-0000-000000000004'', true, ''Motivo suficiente'', true)']) f;
reset role;
set local role authenticated;
-- Ni el desarrollador ni el tester del caso son administradores.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select pg_temp.expect_error('select public.' || f, 'not_admin')
from unnest(array['admin_apps()', 'admin_cases()',
    'admin_decide_app(''a0000000-0000-0000-0000-000000000001'', true)',
    'admin_decide_test(''90000000-0000-0000-0000-000000000004'', true, ''Motivo suficiente'', true)']) f;
select pg_temp.expect_error('insert into testbridge_private.admins(profile_id) select id from public.profiles',
    'permission denied for table admins');
select pg_temp.expect_error('select * from public.admin_decisions', 'permission denied for table admin_decisions');
do $$
begin
    if public.is_admin() or exists(select 1 from storage.objects where name like '90000000-%')
    then raise exception 'FAIL: developer has admin access'; end if;
end $$;

select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
do $$
declare
    v_cases jsonb := public.admin_cases();
begin
    if not public.is_admin()
       or (select count(*) from public.admin_apps() where app_id::text like 'a0000000-%') <> 2
       or (select string_agg(right(c->>'assignment_id', 1) || (c->>'can_be_approved'), ',' order by c->>'assignment_id')
           from jsonb_array_elements(v_cases) c where c->>'assignment_id' like '90000000-%')
          <> '3true,4true,6false'
       or (select c->'objection'->>'reply' is null or jsonb_array_length(c->'days') <> 12
               or jsonb_array_length(c->'feedback') <> 2
           from jsonb_array_elements(v_cases) c where c->>'assignment_id' = '90000000-0000-0000-0000-000000000004')
       or not exists(select 1 from storage.objects where name like '90000000-%')
    then raise exception 'FAIL: admin lists'; end if;
end $$;
select pg_temp.expect_error('select public.admin_decide_test(''90000000-0000-0000-0000-00000000000' || c, e)
from (values
    ('4'', true, ''corto'', true)', 'reason_required'),
    ('4'', true, ''Motivo suficiente'', false)', 'reply_arrived'),
    ('6'', true, ''Motivo suficiente'', true)', 'requirements_missing'),
    ('4'', false, ''Motivo suficiente'', true)', 'fault_required'),
    ('4'', false, ''Motivo suficiente'', true, ''otro'')', 'fault_required'),
    ('2'', false, ''Motivo suficiente'', true)', 'already_decided')) v(c, e);
select pg_temp.expect_error('select public.admin_decide_app(''a0000000-0000-0000-0000-000000000002'', false)', 'reason_required');
select public.admin_decide_test('90000000-0000-0000-0000-000000000003', true, 'La evidencia alternativa es correcta.', false);
select public.admin_decide_test('90000000-0000-0000-0000-000000000004', false, 'El feedback no tiene sentido.', true, 'tester');
select public.admin_decide_app('a0000000-0000-0000-0000-000000000001', true);
select public.admin_decide_app('a0000000-0000-0000-0000-000000000002', false, 'El enlace no funciona.');
select pg_temp.expect_error('select public.admin_decide_test(''90000000-0000-0000-0000-000000000004'', true, ''Motivo suficiente'', true)', 'already_decided');
select pg_temp.expect_error('select public.admin_decide_app(''a0000000-0000-0000-0000-000000000002'', true)', 'already_decided');
-- El tester y el desarrollador leen el motivo.
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
do $$
begin
    if not exists(select 1 from public.my_tests() where assignment_id = '90000000-0000-0000-0000-000000000004'
                  and status = 'rejected' and decision_reason = 'El feedback no tiene sentido.')
    then raise exception 'FAIL: decision not visible to tester'; end if;
end $$;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
do $$
begin
    if not exists(select 1 from public.app_testers('60000000-0000-0000-0000-000000000001')
                  where assignment_id = '90000000-0000-0000-0000-000000000003'
                    and status = 'approved' and decision_reason is not null)
       or not exists(select 1 from public.apps where id = 'a0000000-0000-0000-0000-000000000002'
                     and status = 'rejected' and rejection_reason = 'El enlace no funciona.')
    then raise exception 'FAIL: decision not visible to developer'; end if;
end $$;
reset role;
do $$
begin
    if (select string_agg(status, ',' order by id) from public.tests where id::text like 'b0000000-%') <> 'pending_payment,cancelled'
       or (select count(*) from public.admin_decisions d join public.profiles p on p.id = d.admin_id
           where p.auth_user_id = '10000000-0000-0000-0000-000000000003') <> 4
       or exists(select 1 from public.balance_movements where assignment_id::text like '90000000-%')
    then raise exception 'FAIL: decision records'; end if;
end $$;
-- Una cuenta suspendida pierde el acceso aunque siga en la lista.
update public.profiles set status = 'suspended' where auth_user_id = '10000000-0000-0000-0000-000000000003';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000003', true);
select pg_temp.expect_error('select public.admin_cases()', 'not_admin');
reset role;

-- Niveles. Cada letra es un resultado: A aprobada, T falla del tester, D corte del
-- desarrollador, P de TestBridge. El usuario 9 conserva solo estos resultados.
create temp table level_fixture as
select p.id as tester, (select id from public.profiles where auth_user_id = '10000000-0000-0000-0000-000000000007') as developer
from public.profiles p where p.auth_user_id = '10000000-0000-0000-0000-000000000009';
insert into public.tests(id, app_id, owner_id, status)
select ('c0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, '60000000-0000-0000-0000-000000000001', developer, 'running'
from level_fixture, generate_series(1, 40) n;
create function pg_temp.level_after(results text) returns text language plpgsql as $$
declare
    v record;
begin
    delete from public.test_assignments where test_id::text like 'c0000000-%';
    insert into public.test_assignments(test_id, developer_id, tester_id, status, enrolled_at,
        submitted_at, approved_at, developer_accepted_at, ended_at, end_reason)
    select ('c0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, developer, tester,
           case c when 'A' then 'approved' when 'T' then 'abandoned' else 'rejected' end,
           d - interval '15 days', d - interval '1 hour',
           case when c = 'A' then d end, case when c = 'A' then d end,
           case when c <> 'A' then d end,
           case c when 'T' then 'tester' when 'D' then 'developer' when 'P' then 'platform' end
    from level_fixture, regexp_split_to_table(results, '') with ordinality x(c, n),
         lateral (select now() - interval '60 days' + n * interval '1 day' as d) t;
    perform set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
    select * into v from testbridge_private.my_level();
    return concat_ws(' ', v.level, v.test_limit, v.completed, v.recent_completed || '/' || v.recent, coalesce(v.missing::text, '-'));
end $$;
-- Las pruebas anteriores de este usuario no deben influir.
update public.test_assignments set status = 'rejected', approved_at = null, ended_at = now(), end_reason = 'platform'
where tester_id = (select tester from level_fixture) and status not in ('active', 'reserved');
do $$
declare
    v record;
begin
    for v in select r, expected, pg_temp.level_after(r) as got from (values
        ('D', '0 5 0 0/0 5'),
        ('AAAA', '0 5 4 4/4 1'),
        ('AAAADPA', '1 10 5 5/5 10'),
        -- Una falla temprana exige llegar a 9 de 10.
        ('TAAAAA', '0 5 5 5/6 4'),
        ('TAAAAAAAAA', '1 10 9 9/10 6'),
        ('AAAAAT', '0 5 5 5/6 4'),
        (repeat('A', 15), '2 20 15 15/15 -'),
        (repeat('A', 15) || 'T', '2 20 15 15/16 -'),
        (repeat('A', 15) || 'TT', '1 10 15 15/17 3'),
        -- Otra aprobada sin llegar a 90% no sube ni baja.
        (repeat('A', 15) || 'TTA', '1 10 16 16/18 2'),
        (repeat('A', 15) || 'TTAAA', '2 20 18 18/20 -'),
        (repeat('A', 15) || 'TTT', '0 5 15 15/18 18'),
        -- Lo anterior a las ultimas 20 ya no pesa.
        ('TTTT' || repeat('A', 20), '2 20 20 20/20 -')
    ) x(r, expected) loop
        if v.got <> v.expected then
            raise exception 'FAIL: level % expected % got %', v.r, v.expected, v.got;
        end if;
        -- Con las que dice que faltan, sube; con una menos, no.
        if split_part(v.got, ' ', 5) <> '-' and (
            left(pg_temp.level_after(v.r || repeat('A', split_part(v.got, ' ', 5)::integer)), 1) <= left(v.got, 1)
            or left(pg_temp.level_after(v.r || repeat('A', split_part(v.got, ' ', 5)::integer - 1)), 1) > left(v.got, 1)) then
            raise exception 'FAIL: missing tests for %', v.r;
        end if;
    end loop;
end $$;
set local role anon;
select pg_temp.expect_error('select public.my_level()', 'permission denied for function my_level');
reset role;
set local role authenticated;
select pg_temp.expect_error('select testbridge_private.tester_level(''10000000-0000-0000-0000-000000000009'')',
    'permission denied for function tester_level');
reset role;

-- El cupo calculado se aplica a la operacion real de reserva, no solo a la tarjeta.
-- Todas las filas de este bloque pertenecen al usuario de prueba 9.
update public.test_assignments set reserved_until = now() - interval '1 second'
where tester_id = (select tester from level_fixture) and status = 'reserved';
insert into public.tests(id, app_id, owner_id, status)
select ('d0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid,
       '60000000-0000-0000-0000-000000000001', developer, 'running'
from level_fixture, generate_series(1, 21) n;
select pg_temp.level_after(repeat('A', 5));
set local role authenticated;
do $$
begin
    if not exists(select 1 from public.my_level() where level = 1 and test_limit = 10 and ongoing = 0)
    then raise exception 'FAIL: trusted level RPC'; end if;
    for i in 1..10 loop
        perform public.take_test(('d0000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid);
    end loop;
    if not exists(select 1 from public.my_level() where ongoing = 10)
    then raise exception 'FAIL: trusted count'; end if;
end $$;
select pg_temp.expect_error('select public.take_test(''d0000000-0000-0000-0000-000000000011'')', 'limit_reached');
reset role;
update public.test_assignments set reserved_until = now() - interval '1 second'
where tester_id = (select tester from level_fixture) and test_id::text like 'd0000000-%';
select pg_temp.level_after(repeat('A', 15));
set local role authenticated;
do $$
begin
    if not exists(select 1 from public.my_level() where level = 2 and test_limit = 20 and ongoing = 0)
    then raise exception 'FAIL: experienced level RPC'; end if;
    for i in 1..20 loop
        perform public.take_test(('d0000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid);
    end loop;
    if not exists(select 1 from public.my_level() where ongoing = 20)
    then raise exception 'FAIL: experienced count'; end if;
end $$;
select pg_temp.expect_error('select public.take_test(''d0000000-0000-0000-0000-000000000021'')', 'limit_reached');
reset role;
select pg_temp.level_after(repeat('A', 15) || 'TT');
set local role authenticated;
do $$
begin
    if not exists(select 1 from public.my_level() where level = 1 and test_limit = 10 and ongoing = 20)
    then raise exception 'FAIL: demotion removed reservations'; end if;
    perform public.take_test('d0000000-0000-0000-0000-000000000001');
end $$;
select pg_temp.expect_error('select public.take_test(''d0000000-0000-0000-0000-000000000021'')', 'limit_reached');
reset role;
do $$
begin
    if not exists(select 1 from public.admin_decisions where assignment_id = '90000000-0000-0000-0000-000000000004' and fault = 'tester' and not approved)
    then raise exception 'FAIL: attribution not recorded'; end if;
end $$;

-- Pagos en testnet. El usuario 7 paga la prueba b...01, aprobada y sin pago.
delete from testbridge_private.payment_settings;
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select pg_temp.expect_error('select public.create_order(''b0000000-0000-0000-0000-000000000001'')', 'payments_closed');
select pg_temp.expect_error('insert into testbridge_private.payment_settings(chain_id) values (97)', 'permission denied for table payment_settings');
reset role;
insert into testbridge_private.payment_settings(chain_id, token_address, token_decimals, recipient)
values (97, '0x1111111111111111111111111111111111111111', 18, '0x2222222222222222222222222222222222222222');
select pg_temp.expect_error('update testbridge_private.payment_settings set chain_id = 56',
    'new row for relation "payment_settings" violates check constraint "payment_settings_chain_id_check"');
set local role anon;
select pg_temp.expect_error('select public.' || f, 'permission denied for function ' || split_part(f, '(', 1))
from unnest(array['my_orders()', 'create_order(''b0000000-0000-0000-0000-000000000001'')',
    'begin_payment_check(''b0000000-0000-0000-0000-000000000001'', '''')',
    'confirm_payment(null, null, null, null, null, null)']) f;
reset role;
set local role authenticated;
-- Una app rechazada o ajena no se puede pagar.
select pg_temp.expect_error('select public.create_order(''b0000000-0000-0000-0000-000000000002'')', 'order_unavailable');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error('select public.create_order(''b0000000-0000-0000-0000-000000000001'')', 'order_unavailable');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select public.create_order('b0000000-0000-0000-0000-000000000001');
select set_config('testbridge.order', order_id::text, true), set_config('testbridge.amount', amount, true)
from public.my_orders() where test_id = 'b0000000-0000-0000-0000-000000000001';
select public.create_order('b0000000-0000-0000-0000-000000000001');
do $$
begin
    if (select count(*) from public.my_orders() where test_id = 'b0000000-0000-0000-0000-000000000001'
        and not paid and amount = current_setting('testbridge.amount')
        and amount::numeric between 16.0001 and 16.0999) <> 1
    then raise exception 'FAIL: order not stable'; end if;
    if public.begin_payment_check(current_setting('testbridge.order')::uuid, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')->>'amount'
       <> current_setting('testbridge.amount') then raise exception 'FAIL: payment check'; end if;
end $$;
select pg_temp.expect_error('select public.begin_payment_check(''' || current_setting('testbridge.order') || ''', ''0x12'')', 'invalid_hash');
-- El desarrollador no puede darse por pagado.
select pg_temp.expect_error('select public.confirm_payment(null, null, null, null, null, null)', 'permission denied for function confirm_payment');
select pg_temp.expect_error('select testbridge_private.confirm_payment(null, null, null, null, null, null)', 'permission denied for function confirm_payment');
select pg_temp.expect_error('update public.payment_orders set status = ''paid''', 'permission denied for table payment_orders');
select pg_temp.expect_error('select * from public.payment_checks', 'permission denied for table payment_checks');
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000009', true);
select pg_temp.expect_error('select public.begin_payment_check(''' || current_setting('testbridge.order') || ''', ''0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'')', 'order_closed');
do $$
begin
    if exists(select 1 from public.payment_orders where id = current_setting('testbridge.order')::uuid)
    then raise exception 'FAIL: order leaked'; end if;
end $$;
reset role;
set local role service_role;
select pg_temp.expect_error(format('select public.confirm_payment(%L, %L, %L, %s, 10, %L)',
    current_setting('testbridge.order'), '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', '0x3333333333333333333333333333333333333333', a, t), e)
from (values ('16', now(), 'wrong_amount'),
             (current_setting('testbridge.amount'), now() - interval '2 minutes', 'too_old')) v(a, t, e);
select public.confirm_payment(current_setting('testbridge.order')::uuid, '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', '0x3333333333333333333333333333333333333333',
    current_setting('testbridge.amount')::numeric, 10, now());
select pg_temp.expect_error(format('select public.confirm_payment(%L, %L, %L, %s, 10, now())',
    current_setting('testbridge.order'), '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', '0x3333333333333333333333333333333333333333', current_setting('testbridge.amount')), 'order_closed');
reset role;
do $$
begin
    if (select status from public.tests where id = 'b0000000-0000-0000-0000-000000000001') <> 'recruiting'
       or (select count(*) from public.payments where tx_hash = '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa') <> 1
    then raise exception 'FAIL: payment does not open the test'; end if;
end $$;
-- La misma transaccion no paga otro pedido.
update public.tests set status = 'pending_payment' where id = '70000000-0000-0000-0000-000000000006';
set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000007', true);
select public.create_order('70000000-0000-0000-0000-000000000006');
select set_config('testbridge.order', order_id::text, true), set_config('testbridge.amount', amount, true)
from public.my_orders() where test_id = '70000000-0000-0000-0000-000000000006';
select pg_temp.expect_error('select public.begin_payment_check(''' || current_setting('testbridge.order') || ''', ''0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'')', 'tx_used');
select count(public.begin_payment_check(current_setting('testbridge.order')::uuid, '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')) from generate_series(1, 30);
select pg_temp.expect_error('select public.begin_payment_check(''' || current_setting('testbridge.order') || ''', ''0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'')', 'too_many_checks');
reset role;
set local role service_role;
select pg_temp.expect_error(format('select public.confirm_payment(%L, %L, %L, %s, 10, now())',
    current_setting('testbridge.order'), '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', '0x3333333333333333333333333333333333333333', current_setting('testbridge.amount')), 'tx_used');
reset role;

rollback;
