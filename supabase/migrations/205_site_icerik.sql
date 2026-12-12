-- 205 · Site içerikleri, menü kategorileri, SSS  (E8)
-- Yalnız yeni tablolar ve okuma fonksiyonları.

create table if not exists public.site_content (
  key text primary key check (key ~ '^[a-z][a-z0-9_]{1,39}$'),   -- ör. ana_slaytlar, ust_bant, bulten
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references public.profiles (id) on delete set null
);

create table if not exists public.site_categories (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.site_categories (id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name text not null check (char_length(trim(name)) between 2 and 60),
  kind text not null check (kind in ('cihaz', 'aksesuar', 'sayfa')),
  filter jsonb not null default '{}'::jsonb,   -- ör. {"sub":"Yenilenmiş"} ya da {"category":"Kılıf"}
  description text check (description is null or char_length(description) <= 1000),
  in_menu boolean not null default true,
  active boolean not null default true,
  sort integer not null default 100,
  created_at timestamptz not null default now()
);

create table if not exists public.site_faq (
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('genel', 'kategori', 'urun')),
  category_slug text references public.site_categories (slug) on update cascade on delete cascade,
  product_id uuid references public.products (id) on delete cascade,
  accessory_id uuid references public.accessories (id) on delete cascade,
  question text not null check (char_length(trim(question)) between 5 and 200),
  answer text not null check (char_length(trim(answer)) between 2 and 3000),
  active boolean not null default true,
  sort integer not null default 100,
  created_at timestamptz not null default now(),
  check ((scope = 'genel' and category_slug is null and product_id is null and accessory_id is null)
      or (scope = 'kategori' and category_slug is not null and product_id is null and accessory_id is null)
      or (scope = 'urun' and category_slug is null and ((product_id is not null) <> (accessory_id is not null))))
);
create index if not exists site_faq_scope_idx on public.site_faq (scope, category_slug);

alter table public.site_content enable row level security;
alter table public.site_categories enable row level security;
alter table public.site_faq enable row level security;
revoke all on public.site_content, public.site_categories, public.site_faq from anon;
grant select, insert, update, delete on public.site_content, public.site_categories, public.site_faq to authenticated;
create policy site_content_sel on public.site_content for select to authenticated using (is_active_user());
create policy site_content_mod on public.site_content for all to authenticated using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));
create policy site_categories_sel on public.site_categories for select to authenticated using (is_active_user());
create policy site_categories_mod on public.site_categories for all to authenticated using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));
create policy site_faq_sel on public.site_faq for select to authenticated using (is_active_user());
create policy site_faq_mod on public.site_faq for all to authenticated using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));

-- Herkese açık: tüm site içerikleri, menü ve genel SSS
create or replace function public.site_content_public()
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select jsonb_build_object(
    'content', coalesce((select jsonb_object_agg(key, value) from site_content), '{}'::jsonb),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'parent_id', parent_id, 'slug', slug, 'name', name, 'kind', kind,
                                     'filter', filter, 'description', description, 'in_menu', in_menu) order by sort, name)
                              from site_categories where active), '[]'::jsonb),
    'faq', coalesce((select jsonb_agg(jsonb_build_object('q', question, 'a', answer) order by sort, created_at)
                       from site_faq where active and scope = 'genel'), '[]'::jsonb))
$$;

-- Herkese açık: bir kategori ya da ürün için SSS (ürüne özel olanlar önce)
create or replace function public.site_faq_public(p_category text default null, p_product uuid default null, p_accessory uuid default null)
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce(jsonb_agg(jsonb_build_object('q', question, 'a', answer, 'scope', scope)
                            order by case scope when 'urun' then 0 when 'kategori' then 1 else 2 end, sort, created_at), '[]'::jsonb)
    from site_faq
   where active and (
         (scope = 'urun' and ((p_product is not null and product_id = p_product) or (p_accessory is not null and accessory_id = p_accessory)))
      or (scope = 'kategori' and p_category is not null and category_slug = p_category))
$$;

grant execute on function public.site_content_public() to anon, authenticated, service_role;
grant execute on function public.site_faq_public(text, uuid, uuid) to anon, authenticated, service_role;

insert into public.schema_migrations (num, file) values (205, '205_site_icerik.sql') on conflict (num) do nothing;
