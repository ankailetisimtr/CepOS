-- 201 · Site siparişleri, satış kanalı, PayTR ödeme türü  (E1, E2, E12)
-- Yalnız ekleme. Mevcut ekranlar etkilenmez:
--   * sales.channel varsayılanı 'magaza'; mağaza satışları aynen yazılır.
--   * sale_payments ödeme türlerine yalnız 'paytr' eklenir; mevcut değerler aynı kalır.

-- E1: satış kanalı ve sipariş bağlantısı
alter table public.sales add column if not exists channel text not null default 'magaza';
alter table public.sales drop constraint if exists sales_channel_check;
alter table public.sales add constraint sales_channel_check check (channel in ('magaza', 'site'));
alter table public.sales add column if not exists web_order_id uuid;

-- E12: site kart ödemeleri POS mutabakatına karışmasın
alter table public.sale_payments drop constraint if exists sale_payments_method_check;
alter table public.sale_payments add constraint sale_payments_method_check
  check (method = any (array['nakit', 'pos', 'havale', 'hediye_ceki', 'paytr']));

-- E2: site siparişleri
create sequence if not exists public.web_order_seq;

create table if not exists public.web_orders (
  id uuid primary key default gen_random_uuid(),
  order_no text not null unique default ('W-' || lpad(nextval('public.web_order_seq')::text, 6, '0')),
  status text not null default 'odeme_bekliyor'
    check (status in ('odeme_bekliyor', 'odendi', 'hazirlaniyor', 'kargoda', 'teslim_edildi', 'iptal', 'iade')),
  pay_method text not null check (pay_method in ('kart', 'havale')),
  installments integer not null default 1 check (installments between 1 and 12),
  delivery text not null default 'kargo' check (delivery in ('kargo', 'magaza')),
  contact_id uuid references public.contacts (id) on delete set null,
  member_id uuid references public.loyalty_members (id) on delete set null,
  customer jsonb not null default '{}'::jsonb,   -- ad, telefon, e-posta
  shipping jsonb not null default '{}'::jsonb,   -- il, ilçe, açık adres
  subtotal numeric(12, 2) not null default 0 check (subtotal >= 0),
  discount numeric(12, 2) not null default 0 check (discount >= 0),
  points_used integer not null default 0 check (points_used >= 0),
  shipping_fee numeric(12, 2) not null default 0 check (shipping_fee >= 0),
  total numeric(12, 2) not null default 0 check (total >= 0),
  paytr_oid text unique,
  pay_deadline timestamptz,
  paid_at timestamptz,
  cargo jsonb not null default '{}'::jsonb,      -- Geliver gönderi ve takip bilgisi
  consents jsonb not null default '{}'::jsonb,   -- sözleşme ve İYS onayları (zaman damgalı)
  sale_id uuid references public.sales (id) on delete set null,
  ip_hash text,
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists web_orders_status_idx on public.web_orders (status, created_at desc);
create index if not exists web_orders_contact_idx on public.web_orders (contact_id);

create table if not exists public.web_order_lines (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.web_orders (id) on delete cascade,
  line_no integer not null,
  kind text not null check (kind in ('cihaz', 'aksesuar', 'paket', 'garanti')),
  parent_id uuid references public.web_order_lines (id) on delete cascade, -- paket bileşeni ise paket satırı
  product_id uuid references public.products (id),
  accessory_id uuid references public.accessories (id),
  package_id uuid references public.protection_packages (id),
  warranty_package_id uuid references public.warranty_packages (id),
  title text not null check (char_length(title) between 1 and 160),
  qty integer not null default 1 check (qty between 1 and 20),
  unit_price numeric(12, 2) not null check (unit_price >= 0),
  discount numeric(12, 2) not null default 0 check (discount >= 0),
  meta jsonb not null default '{}'::jsonb,         -- garanti: IMEI, cihaz; paket: yuva seçimi
  unique (order_id, line_no),
  check (
    (kind = 'cihaz' and product_id is not null and qty = 1)
    or (kind = 'aksesuar' and accessory_id is not null)
    or (kind = 'paket' and package_id is not null)
    or (kind = 'garanti' and warranty_package_id is not null)
  )
);
create index if not exists web_order_lines_order_idx on public.web_order_lines (order_id);

create table if not exists public.web_order_events (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.web_orders (id) on delete cascade,
  status_from text,
  status_to text not null,
  note text,
  actor text not null default 'site', -- site | paytr | geliver | personel adı
  created_at timestamptz not null default now()
);
create index if not exists web_order_events_order_idx on public.web_order_events (order_id, created_at);

alter table public.sales drop constraint if exists sales_web_order_id_fkey;
alter table public.sales add constraint sales_web_order_id_fkey
  foreign key (web_order_id) references public.web_orders (id) on delete set null;

-- Güvenlik: tarayıcı (anon) erişemez; personel yalnız okur; yazma yalnız sunucu (service role) ve fonksiyonlardan.
alter table public.web_orders enable row level security;
alter table public.web_order_lines enable row level security;
alter table public.web_order_events enable row level security;
revoke all on public.web_orders, public.web_order_lines, public.web_order_events from anon, authenticated;
revoke all on sequence public.web_order_seq from anon, authenticated;
grant select on public.web_orders, public.web_order_lines, public.web_order_events to authenticated;
create policy web_orders_sel on public.web_orders for select to authenticated using (is_active_user());
create policy web_order_lines_sel on public.web_order_lines for select to authenticated using (is_active_user());
create policy web_order_events_sel on public.web_order_events for select to authenticated using (is_active_user());

insert into public.schema_migrations (num, file) values (201, '201_site_siparisler.sql') on conflict (num) do nothing;
