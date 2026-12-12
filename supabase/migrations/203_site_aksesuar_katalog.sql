-- 203 · Aksesuar–telefon modeli uyumu ve aksesuar site kataloğu  (E5, E6)
-- Yalnız yeni tablolar ve fonksiyonlar. accessories tablosu değişmez.

-- E5: Aksesuarın uyumlu olduğu telefon modelleri
create table if not exists public.accessory_models (
  id uuid primary key default gen_random_uuid(),
  accessory_id uuid not null references public.accessories (id) on delete cascade,
  brand text not null check (char_length(trim(brand)) between 2 and 30),
  model text not null check (char_length(trim(model)) between 1 and 60),
  created_at timestamptz not null default now(),
  unique (accessory_id, brand, model)
);
create index if not exists accessory_models_bm_idx on public.accessory_models (lower(brand), lower(model));

-- E6: Aksesuarın sitede görünen bilgileri
create table if not exists public.accessory_catalog (
  accessory_id uuid primary key references public.accessories (id) on delete cascade,
  published boolean not null default false,
  universal boolean not null default false,   -- true: tüm telefonlara uyar (ör. şarj aleti); false: yalnız accessory_models'teki modeller
  title text check (title is null or char_length(title) <= 120),
  description text check (description is null or char_length(description) <= 3000),
  highlights text[] not null default '{}',
  featured boolean not null default false,
  sort integer not null default 0,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references public.profiles (id) on delete set null
);

create table if not exists public.accessory_catalog_photos (
  id uuid primary key default gen_random_uuid(),
  accessory_id uuid not null references public.accessories (id) on delete cascade,
  path text not null unique,
  sort integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists accessory_catalog_photos_acc_idx on public.accessory_catalog_photos (accessory_id, sort);

-- Güvenlik: personel okur; düzenleme aksesuar yönetme yetkisiyle; tarayıcı yalnız aşağıdaki fonksiyonla okur.
alter table public.accessory_models enable row level security;
alter table public.accessory_catalog enable row level security;
alter table public.accessory_catalog_photos enable row level security;
revoke all on public.accessory_models, public.accessory_catalog, public.accessory_catalog_photos from anon;
grant select, insert, update, delete on public.accessory_models, public.accessory_catalog, public.accessory_catalog_photos to authenticated;
create policy accessory_models_sel on public.accessory_models for select to authenticated using (is_active_user());
create policy accessory_models_mod on public.accessory_models for all to authenticated
  using (is_active_user() and has_perm('manage_accessories')) with check (is_active_user() and has_perm('manage_accessories'));
create policy accessory_catalog_sel on public.accessory_catalog for select to authenticated using (is_active_user());
create policy accessory_catalog_mod on public.accessory_catalog for all to authenticated
  using (is_active_user() and has_perm('manage_accessories')) with check (is_active_user() and has_perm('manage_accessories'));
create policy accessory_catalog_photos_sel on public.accessory_catalog_photos for select to authenticated using (is_active_user());
create policy accessory_catalog_photos_mod on public.accessory_catalog_photos for all to authenticated
  using (is_active_user() and has_perm('manage_accessories')) with check (is_active_user() and has_perm('manage_accessories'));

-- Aksesuar bir telefon modeline uyar mı?
create or replace function public._site_acc_fits(p_acc uuid, p_brand text, p_model text)
returns boolean
language sql stable security definer set search_path to 'public'
as $$
  select p_brand is null or p_model is null
      or coalesce((select universal from accessory_catalog where accessory_id = p_acc), false)
      or exists (select 1 from accessory_models m where m.accessory_id = p_acc
                  and lower(m.brand) = lower(trim(p_brand)) and lower(m.model) = lower(trim(p_model)))
$$;

-- Herkese açık aksesuar kataloğu. p: {"brand","model","category"} (hepsi isteğe bağlı)
-- Stok adedi verilmez; yalnız "stokta var mı".
create or replace function public.accessory_catalog_public(p jsonb default '{}'::jsonb)
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce(jsonb_agg(x order by (x ->> 'featured')::boolean desc, (x ->> 'sort')::int, x ->> 'title'), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', a.id, 'title', coalesce(c.title, a.name), 'category', a.category, 'variant', a.variant_label,
      'price', a.sale_price, 'in_stock', a.stock_qty > 0, 'description', c.description, 'highlights', to_jsonb(c.highlights),
      'featured', c.featured, 'sort', c.sort, 'universal', c.universal,
      'models', coalesce((select jsonb_agg(jsonb_build_object('brand', m.brand, 'model', m.model) order by m.brand, m.model)
                            from accessory_models m where m.accessory_id = a.id), '[]'::jsonb),
      'photos', coalesce((select jsonb_agg(ph.path order by ph.sort, ph.created_at) from accessory_catalog_photos ph where ph.accessory_id = a.id), '[]'::jsonb)
    ) x
    from accessories a join accessory_catalog c on c.accessory_id = a.id
    where c.published and a.active and not a.is_service and a.sale_price is not null
      and (nullif(p ->> 'category', '') is null or a.category = p ->> 'category')
      and _site_acc_fits(a.id, nullif(p ->> 'brand', ''), nullif(p ->> 'model', ''))
  ) t
$$;

-- Sitede seçilebilecek telefon modelleri (uyumlu ürünü olanlar)
create or replace function public.site_phone_models()
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce(jsonb_agg(jsonb_build_object('brand', brand, 'model', model) order by brand, model), '[]'::jsonb)
  from (select distinct m.brand, m.model from accessory_models m
          join accessories a on a.id = m.accessory_id and a.active
          join accessory_catalog c on c.accessory_id = a.id and c.published) t
$$;

revoke all on function public._site_acc_fits(uuid, text, text) from public, anon;
grant execute on function public._site_acc_fits(uuid, text, text) to authenticated, service_role;
grant execute on function public.accessory_catalog_public(jsonb) to anon, authenticated, service_role;
grant execute on function public.site_phone_models() to anon, authenticated, service_role;

insert into public.schema_migrations (num, file) values (203, '203_site_aksesuar_katalog.sql') on conflict (num) do nothing;
