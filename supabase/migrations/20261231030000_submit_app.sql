-- TestBridge / Etapa B. Publicacion de una app por su desarrollador.
-- Queda en revision: nadie mas la ve hasta que se apruebe.
begin;

-- Iconos: bucket privado, una carpeta por perfil. El cliente solo sube.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('testbridge-app-icons', 'testbridge-app-icons', false, 2097152, array['image/png']);

alter table public.apps add column icon_path text unique
    constraint apps_icon_path_owner check (
        char_length(icon_path) <= 200 and starts_with(icon_path, owner_id::text || '/')
    );

-- Un desarrollador no puede tener la misma app dos veces en curso. Entre
-- desarrolladores distintos decide la revision, para que nadie pueda
-- bloquear al dueno verdadero enviando antes su identificador.
create unique index apps_owner_package_open_idx on public.apps(owner_id, package_name)
    where status in ('pending_review', 'approved');

create function testbridge_private.can_upload_icon(object_name text)
returns boolean language sql volatile security definer set search_path = ''
as $$
    select testbridge_private.can_participate()
       and object_name ~ ('^' || testbridge_private.current_profile_id()::text || '/[0-9a-f-]{36}[.]png$')
       -- Limite diario para que no se use como almacenamiento.
       and (select count(*) from storage.objects o
            where o.bucket_id = 'testbridge-app-icons'
              and starts_with(o.name, testbridge_private.current_profile_id()::text || '/')
              and o.created_at > now() - interval '1 day') < 20
$$;
revoke all on function testbridge_private.can_upload_icon(text)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.can_upload_icon(text) to authenticated;

create policy testbridge_icons_upload on storage.objects for insert to authenticated
    with check (bucket_id = 'testbridge-app-icons' and testbridge_private.can_upload_icon(name));

-- Ve un icono quien lo subio o quien puede ver la app (RLS de public.apps).
create policy testbridge_icons_read on storage.objects for select to authenticated
    using (bucket_id = 'testbridge-app-icons' and (
        starts_with(name, (select testbridge_private.current_profile_id())::text || '/')
        or exists (select 1 from public.apps a where a.icon_path = objects.name)
    ));

create function testbridge_private.submit_app(
    p_name text, p_package_name text, p_description text, p_opt_in_url text, p_icon_path text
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

    insert into public.apps (owner_id, name, package_name, description, icon_path)
    values (v_owner, btrim(p_name), p_package_name, btrim(p_description), p_icon_path)
    returning id into v_app;
    insert into public.tests (app_id, owner_id) values (v_app, v_owner) returning id into v_test;
    insert into public.test_links (test_id, opt_in_url) values (v_test, v_link);
    return v_app;
end
$$;
revoke all on function testbridge_private.submit_app(text, text, text, text, text)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.submit_app(text, text, text, text, text) to authenticated;

create function public.submit_app(
    p_name text, p_package_name text, p_description text, p_opt_in_url text, p_icon_path text
)
returns uuid language sql security invoker set search_path = ''
as $$
    select testbridge_private.submit_app(p_name, p_package_name, p_description, p_opt_in_url, p_icon_path)
$$;
revoke all on function public.submit_app(text, text, text, text, text)
    from public, anon, authenticated, service_role;
grant execute on function public.submit_app(text, text, text, text, text) to authenticated;

commit;
