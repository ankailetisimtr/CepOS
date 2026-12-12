-- 202 · Site stok ayırma  (E3)
-- Ödemeye geçince ürünler süreli ayrılır:
--   * Cihaz: durumu 'rezerve' olur (mağaza satamaz; CepOS'un mevcut kuralı).
--   * Aksesuar: ayrılan adet stoktan düşülür (acc_stock_change ile).
-- Ödeme onayında ayırma satışa döner; süre dolunca ya da iptalde her şey geri bırakılır.
-- Bu fonksiyonları yalnız site sunucusu (service role) çalıştırır.

create table if not exists public.stock_holds (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.web_orders (id) on delete cascade,
  product_id uuid references public.products (id),
  accessory_id uuid references public.accessories (id),
  qty integer not null default 1 check (qty between 1 and 20),
  status text not null default 'aktif' check (status in ('aktif', 'satisa_dondu', 'birakildi')),
  expires_at timestamptz not null,
  released_at timestamptz,
  reason text,
  created_at timestamptz not null default now(),
  check ((product_id is not null) <> (accessory_id is not null))
);
create index if not exists stock_holds_active_idx on public.stock_holds (expires_at) where status = 'aktif';
create index if not exists stock_holds_order_idx on public.stock_holds (order_id);
-- Bir cihaz aynı anda yalnız bir aktif site ayırmasında olabilir
create unique index if not exists stock_holds_one_device on public.stock_holds (product_id) where status = 'aktif' and product_id is not null;

alter table public.stock_holds enable row level security;
revoke all on public.stock_holds from anon, authenticated;
grant select on public.stock_holds to authenticated;
create policy stock_holds_sel on public.stock_holds for select to authenticated using (is_active_user());

-- Siparişin tüm stoklu satırlarını ayırır. Bir satır ayrılamazsa hiçbiri ayrılmaz (hata döner).
create or replace function public.web_hold_create(p_order uuid, p_minutes integer)
returns jsonb
language plpgsql security definer set search_path to 'public'
as $$
declare o web_orders; l record; v_exp timestamptz; v_prod products; v_acc accessories; n int := 0;
begin
  if p_minutes is null or p_minutes < 5 or p_minutes > 60 * 24 * 7 then raise exception 'Ayırma süresi 5 dakika ile 7 gün arasında olmalı'; end if;
  select * into o from web_orders where id = p_order for update;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.status <> 'odeme_bekliyor' then raise exception 'Sipariş ödeme beklemiyor (%)', o.status; end if;
  if exists (select 1 from stock_holds where order_id = p_order and status = 'aktif') then raise exception 'Bu siparişte zaten aktif ayırma var'; end if;
  v_exp := now() + make_interval(mins => p_minutes);

  -- Cihazlar
  for l in select * from web_order_lines where order_id = p_order and product_id is not null order by line_no loop
    select * into v_prod from products where id = l.product_id for update;
    if v_prod.id is null or v_prod.item_kind <> 'cihaz' then raise exception 'Cihaz bulunamadı'; end if;
    if v_prod.status <> 'stokta' then raise exception '% artık satışta değil', v_prod.model; end if;
    update products set status = 'rezerve' where id = v_prod.id;
    insert into stock_holds (order_id, product_id, qty, expires_at) values (p_order, v_prod.id, 1, v_exp);
    n := n + 1;
  end loop;

  -- Aksesuarlar (paket bileşenleri dahil; hizmet ürünleri stok tutmaz)
  for l in select accessory_id, sum(qty)::int qty from web_order_lines
            where order_id = p_order and accessory_id is not null group by accessory_id loop
    select * into v_acc from accessories where id = l.accessory_id for update;
    if v_acc.id is null or not v_acc.active then raise exception 'Aksesuar bulunamadı'; end if;
    continue when v_acc.is_service;
    if v_acc.stock_qty < l.qty then raise exception '% için yeterli stok yok', v_acc.name; end if;
    perform acc_stock_change(v_acc.id, -l.qty);
    insert into stock_holds (order_id, accessory_id, qty, expires_at) values (p_order, v_acc.id, l.qty, v_exp);
    n := n + 1;
  end loop;

  update web_orders set pay_deadline = v_exp, updated_at = now() where id = p_order;
  return jsonb_build_object('holds', n, 'expires_at', v_exp);
end $$;

-- Aktif ayırmaları geri bırakır (iptal, ödeme başarısız, süre doldu).
create or replace function public.web_hold_release(p_order uuid, p_reason text default 'iptal')
returns integer
language plpgsql security definer set search_path to 'public'
as $$
declare h stock_holds; n int := 0;
begin
  for h in select * from stock_holds where order_id = p_order and status = 'aktif' for update loop
    if h.product_id is not null then
      update products set status = 'stokta' where id = h.product_id and status = 'rezerve';
    else
      perform acc_stock_change(h.accessory_id, h.qty);
    end if;
    update stock_holds set status = 'birakildi', released_at = now(), reason = left(p_reason, 200) where id = h.id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Süresi dolmuş ve hâlâ ödeme bekleyen siparişleri iptal eder, stoku bırakır. Zamanlanmış iş çağırır.
create or replace function public.web_hold_expire()
returns integer
language plpgsql security definer set search_path to 'public'
as $$
declare o record; n int := 0;
begin
  for o in select w.id from web_orders w
            where w.status = 'odeme_bekliyor'
              and exists (select 1 from stock_holds h where h.order_id = w.id and h.status = 'aktif' and h.expires_at < now())
            for update of w skip locked loop
    perform web_hold_release(o.id, 'süre doldu');
    update web_orders set status = 'iptal', updated_at = now() where id = o.id;
    insert into web_order_events (order_id, status_from, status_to, note, actor)
    values (o.id, 'odeme_bekliyor', 'iptal', 'Ödeme süresi doldu; stok bırakıldı', 'sistem');
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function public.web_hold_create(uuid, integer) from public, anon, authenticated;
revoke all on function public.web_hold_release(uuid, text) from public, anon, authenticated;
revoke all on function public.web_hold_expire() from public, anon, authenticated;
grant execute on function public.web_hold_create(uuid, integer) to service_role;
grant execute on function public.web_hold_release(uuid, text) to service_role;
grant execute on function public.web_hold_expire() to service_role;

-- Her 5 dakikada süresi dolan ayırmaları bırak (pg_cron; adı CepOS'un 'anka-' düzenine uyar)
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'anka-site-stok-birak';
    perform cron.schedule('anka-site-stok-birak', '*/5 * * * *', 'select public.web_hold_expire()');
  end if;
end $$;

insert into public.schema_migrations (num, file) values (202, '202_site_stok_ayirma.sql') on conflict (num) do nothing;
