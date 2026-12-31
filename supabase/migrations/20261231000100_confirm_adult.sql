-- TestBridge / Etapa B. Declaracion de mayoria de edad del propio usuario.
-- El cliente no envia fecha ni identidad: ambas las determina el servidor.
begin;

create function testbridge_private.confirm_adult()
returns void language plpgsql security definer set search_path = ''
as $$
begin
    -- Conserva la primera fecha si se confirma mas de una vez.
    update public.profiles
       set adult_confirmed_at = coalesce(adult_confirmed_at, now())
     where auth_user_id = (select auth.uid()) and status = 'active';
    if not found then
        raise exception 'Active profile required' using errcode = '42501';
    end if;
end
$$;
revoke all on function testbridge_private.confirm_adult()
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.confirm_adult() to authenticated;

-- Punto de entrada de la API; la funcion con privilegios no queda expuesta.
create function public.confirm_adult()
returns void language sql security invoker set search_path = ''
as $$
    select testbridge_private.confirm_adult()
$$;
revoke all on function public.confirm_adult()
    from public, anon, authenticated, service_role;
grant execute on function public.confirm_adult() to authenticated;

commit;
