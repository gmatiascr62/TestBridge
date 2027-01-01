-- TestBridge / Etapa D. Pago del desarrollador en la red de prueba (BSC testnet).
-- Esta version solo admite testnet: la red principal exige otra migracion.
begin;

-- Una sola fila, cargada a mano. Sin ella no se pueden crear pedidos.
-- La direccion que recibe es publica; las claves de la billetera nunca se guardan.
create table testbridge_private.payment_settings (
    id boolean primary key default true check (id),
    chain_id integer not null check (chain_id = 97),
    token_address text not null check (token_address ~ '^0x[0-9a-f]{40}$'),
    token_decimals integer not null check (token_decimals between 6 and 18),
    recipient text not null check (recipient ~ '^0x[0-9a-f]{40}$' and recipient <> token_address),
    confirmations integer not null default 15 check (confirmations between 1 and 200)
);
alter table testbridge_private.payment_settings enable row level security;
revoke all on table testbridge_private.payment_settings from public, anon, authenticated, service_role;

-- El pedido conserva los datos con los que se creo, aunque despues cambie la configuracion.
create table public.payment_orders (
    id uuid primary key default gen_random_uuid(),
    test_id uuid not null unique,
    owner_id uuid not null,
    -- 16 USDT mas una fraccion propia que identifica al pedido.
    amount_usdt numeric(20,4) not null check (amount_usdt between 16.0001 and 16.0999),
    chain_id integer not null,
    token_address text not null,
    token_decimals integer not null,
    recipient text not null,
    confirmations integer not null,
    status text not null default 'pending' check (status in ('pending', 'paid')),
    created_at timestamptz not null default now(),
    foreign key (test_id, owner_id) references public.tests(id, owner_id)
);
create unique index payment_orders_pending_amount_idx on public.payment_orders(amount_usdt)
    where status = 'pending';
create index payment_orders_owner_idx on public.payment_orders(owner_id);

-- Una transaccion paga un solo pedido y un pedido se paga una sola vez.
create table public.payments (
    order_id uuid primary key references public.payment_orders(id),
    chain_id integer not null,
    tx_hash text not null check (tx_hash ~ '^0x[0-9a-f]{64}$'),
    from_address text not null check (from_address ~ '^0x[0-9a-f]{40}$'),
    amount_usdt numeric(20,4) not null,
    block_number bigint not null check (block_number > 0),
    block_time timestamptz not null,
    confirmed_at timestamptz not null default now(),
    unique (chain_id, tx_hash)
);

-- Intentos: limitan las consultas y ayudan a resolver un pago que no coincide.
create table public.payment_checks (
    id uuid primary key default gen_random_uuid(),
    order_id uuid not null references public.payment_orders(id),
    tx_hash text not null,
    created_at timestamptz not null default now()
);
create index payment_checks_order_idx on public.payment_checks(order_id, created_at);

alter table public.payment_orders enable row level security;
alter table public.payments enable row level security;
alter table public.payment_checks enable row level security;
revoke all on table public.payment_orders, public.payments, public.payment_checks
    from public, anon, authenticated, service_role;
grant select on table public.payment_orders, public.payments to authenticated;
grant select on table public.payment_orders, public.payments, public.payment_checks to service_role;
create policy payment_orders_read_own on public.payment_orders for select to authenticated
    using (owner_id = (select testbridge_private.current_profile_id()));
create policy payments_read_own on public.payments for select to authenticated
    using (exists (select 1 from public.payment_orders o
                   where o.id = payments.order_id
                     and o.owner_id = (select testbridge_private.current_profile_id())));

create function testbridge_private.create_order(p_test_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_owner uuid;
    v_settings testbridge_private.payment_settings%rowtype;
    v_amount numeric(20,4);
begin
    select id into v_owner from public.profiles
     where auth_user_id = (select auth.uid()) and status = 'active'
       and adult_confirmed_at is not null
     for update;
    if not found then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    perform 1 from public.tests
     where id = p_test_id and owner_id = v_owner and status = 'pending_payment'
       and testbridge_private.is_approved_app(app_id)
     for update;
    if not found then
        raise exception 'order_unavailable' using errcode = '22023';
    end if;
    -- Repetir el pedido devuelve el mismo monto.
    if exists (select 1 from public.payment_orders where test_id = p_test_id) then
        return;
    end if;
    -- El bloqueo ordena los pedidos simultaneos: no repiten monto.
    select * into v_settings from testbridge_private.payment_settings for update;
    if not found then
        raise exception 'payments_closed' using errcode = '22023';
    end if;
    select 16 + n / 10000.0 into v_amount from generate_series(1, 999) n
     where not exists (select 1 from public.payment_orders
                       where status = 'pending' and amount_usdt = 16 + n / 10000.0)
     order by random() limit 1;
    if v_amount is null then
        raise exception 'payments_closed' using errcode = '22023';
    end if;
    insert into public.payment_orders (test_id, owner_id, amount_usdt, chain_id, token_address,
                                       token_decimals, recipient, confirmations)
    values (p_test_id, v_owner, v_amount, v_settings.chain_id, v_settings.token_address,
            v_settings.token_decimals, v_settings.recipient, v_settings.confirmations);
end
$$;

-- La llama la funcion verify-payment con la sesion del desarrollador.
create function testbridge_private.begin_payment_check(p_order_id uuid, p_tx_hash text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
    v_order public.payment_orders%rowtype;
begin
    if not testbridge_private.can_participate() then
        raise exception 'profile_not_allowed' using errcode = '42501';
    end if;
    select * into v_order from public.payment_orders
     where id = p_order_id and owner_id = testbridge_private.current_profile_id()
     for update;
    if not found or v_order.status <> 'pending' then
        raise exception 'order_closed' using errcode = '22023';
    end if;
    if p_tx_hash is null or p_tx_hash !~ '^0x[0-9a-f]{64}$' then
        raise exception 'invalid_hash' using errcode = '22023';
    end if;
    if exists (select 1 from public.payments
               where chain_id = v_order.chain_id and tx_hash = p_tx_hash) then
        raise exception 'tx_used' using errcode = '22023';
    end if;
    if (select count(*) from public.payment_checks
        where order_id = p_order_id and created_at > now() - interval '1 hour') >= 30 then
        raise exception 'too_many_checks' using errcode = '22023';
    end if;
    insert into public.payment_checks (order_id, tx_hash) values (p_order_id, p_tx_hash);
    return jsonb_build_object(
        'chain_id', v_order.chain_id, 'token_address', v_order.token_address,
        'token_decimals', v_order.token_decimals, 'recipient', v_order.recipient,
        'amount', v_order.amount_usdt::text, 'confirmations', v_order.confirmations,
        'created_at', extract(epoch from v_order.created_at)::bigint);
end
$$;

-- Solo el servidor, despues de leer la transaccion en la red.
create function testbridge_private.confirm_payment(
    p_order_id uuid, p_tx_hash text, p_from text, p_amount numeric, p_block bigint, p_block_time timestamptz
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_order public.payment_orders%rowtype;
begin
    select * into v_order from public.payment_orders where id = p_order_id for update;
    if not found or v_order.status <> 'pending' then
        raise exception 'order_closed' using errcode = '22023';
    end if;
    if p_amount is distinct from v_order.amount_usdt then
        raise exception 'wrong_amount' using errcode = '22023';
    end if;
    -- Una transaccion anterior al pedido no puede ser su pago.
    if p_block_time is null or p_block_time < v_order.created_at - interval '1 minute' then
        raise exception 'too_old' using errcode = '22023';
    end if;
    begin
        insert into public.payments (order_id, chain_id, tx_hash, from_address, amount_usdt,
                                     block_number, block_time)
        values (p_order_id, v_order.chain_id, p_tx_hash, p_from, p_amount, p_block, p_block_time);
    exception when unique_violation then
        raise exception 'tx_used' using errcode = '22023';
    end;
    update public.payment_orders set status = 'paid' where id = p_order_id;
    update public.tests set status = 'recruiting'
     where id = v_order.test_id and status = 'pending_payment';
end
$$;

create function public.create_order(p_test_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select testbridge_private.create_order(p_test_id) $$;

create function public.begin_payment_check(p_order_id uuid, p_tx_hash text)
returns jsonb language sql security invoker set search_path = ''
as $$ select testbridge_private.begin_payment_check(p_order_id, p_tx_hash) $$;

create function public.confirm_payment(
    p_order_id uuid, p_tx_hash text, p_from text, p_amount numeric, p_block bigint, p_block_time timestamptz
)
returns void language sql security invoker set search_path = ''
as $$
    select testbridge_private.confirm_payment(p_order_id, p_tx_hash, p_from, p_amount, p_block, p_block_time)
$$;

-- Apps aprobadas propias, con su pedido si ya se creo.
create function public.my_orders()
returns table (test_id uuid, app_name text, icon_path text, test_status text, order_id uuid,
               amount text, chain_id integer, token_address text, recipient text,
               paid boolean, tx_hash text)
language sql stable security invoker set search_path = ''
as $$
    select t.id, a.name, a.icon_path, t.status, o.id, o.amount_usdt::text, o.chain_id,
           o.token_address, o.recipient, p.order_id is not null, p.tx_hash
    from public.apps a
    join public.tests t on t.app_id = a.id
    left join public.payment_orders o on o.test_id = t.id
    left join public.payments p on p.order_id = o.id
    where a.owner_id = testbridge_private.current_profile_id()
      and ((a.status = 'approved' and t.status = 'pending_payment') or o.id is not null)
    order by p.order_id is not null, a.created_at desc
$$;

-- Aprobar una app ya no abre la prueba sin pago.
create or replace function testbridge_private.admin_decide_app(p_app_id uuid, p_approve boolean, p_reason text)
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
    -- Si se aprueba, la prueba sigue en pending_payment hasta confirmar el pago.
    if not p_approve then
        update public.tests set status = 'cancelled'
         where app_id = p_app_id and status = 'pending_payment';
    end if;
    insert into public.admin_decisions (admin_id, app_id, approved, reason)
    values (testbridge_private.current_profile_id(), p_app_id, p_approve, v_reason);
end
$$;

revoke all on function testbridge_private.create_order(uuid),
    testbridge_private.begin_payment_check(uuid, text),
    testbridge_private.confirm_payment(uuid, text, text, numeric, bigint, timestamptz),
    public.create_order(uuid), public.begin_payment_check(uuid, text), public.my_orders(),
    public.confirm_payment(uuid, text, text, numeric, bigint, timestamptz)
    from public, anon, authenticated, service_role;
grant execute on function testbridge_private.create_order(uuid),
    testbridge_private.begin_payment_check(uuid, text),
    public.create_order(uuid), public.begin_payment_check(uuid, text), public.my_orders()
    to authenticated;
grant execute on function
    testbridge_private.confirm_payment(uuid, text, text, numeric, bigint, timestamptz),
    public.confirm_payment(uuid, text, text, numeric, bigint, timestamptz)
    to service_role;

commit;
