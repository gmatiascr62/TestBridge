-- SOLO PILOTO, una vez. Borra las cuatro apps ficticias y todo lo que depende de ellas.
-- Conserva las cuentas y el administrador. Los archivos de Storage se borran aparte, con la
-- API de Storage, usando las rutas que esta consulta muestra antes de borrar.
begin;
create temp table pilot_apps on commit drop as
select id, owner_id, icon_path from public.apps
where package_name in ('com.tuky.app', 'com.maze.app', 'com.google.android.youtube', 'com.android.settings');
create temp table pilot_tests on commit drop as
select id from public.tests where app_id in (select id from pilot_apps);
create temp table pilot_assignments on commit drop as
select id, tester_id from public.test_assignments where test_id in (select id from pilot_tests);

do $$
begin
    if (select count(*) from pilot_apps) <> 4 or (select count(distinct owner_id) from pilot_apps) <> 1
       or not exists (select 1 from testbridge_private.admins a join pilot_apps p on p.owner_id = a.profile_id)
       or (select count(distinct tester_id) from pilot_assignments) > 1
       or exists (select 1 from public.balance_movements) then
        raise exception 'pilot_not_as_expected';
    end if;
end $$;

select 'testbridge-app-icons' as bucket, icon_path as path from pilot_apps where icon_path is not null
union all
select bucket_id, name from storage.objects
where bucket_id = 'testbridge-screenshots'
  and split_part(name, '/', 1) in (select id::text from pilot_assignments);

delete from public.admin_decisions
where app_id in (select id from pilot_apps) or assignment_id in (select id from pilot_assignments);
delete from public.objections where assignment_id in (select id from pilot_assignments);
delete from public.feedback where assignment_id in (select id from pilot_assignments);
delete from public.evidence_requests where assignment_id in (select id from pilot_assignments);
delete from public.test_sessions where assignment_id in (select id from pilot_assignments);
delete from public.check_ins where assignment_id in (select id from pilot_assignments);
delete from public.test_assignments where id in (select id from pilot_assignments);
delete from public.test_links where test_id in (select id from pilot_tests);
delete from public.tests where id in (select id from pilot_tests);
delete from public.apps where id in (select id from pilot_apps);
commit;
