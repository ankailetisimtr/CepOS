-- 218 · Çok seçenekli varyant (ör. kaplama: Doku · Desen · Renk), stoksuz varyant ve telefon modeli listesi
-- Yalnız ekleme. Mevcut tablo ve fonksiyonların mağaza davranışı değişmez.
--  * accessory_families.option_names: varyant adının bölümlerinin adları. Boşsa eskisi gibi tek "varyant adı".
--    Varyant adı bölümleri " · " ile ayrılır (ör. "Süet · Mat · Siyah"); satış, stok ve raporlar adı olduğu gibi kullanır.
--  * Stoksuz varyant: varyantlı ürünün "stok takibi yok" (is_service) işaretli varyantı. Siparişe göre üretilen
--    ürünler içindir (ör. kaplama). Site kataloğunda görünür ve her zaman "stokta" sayılır.
--    Varyantsız hizmetler (kargo ücreti, garanti paketleri) eskisi gibi katalogda görünmez.
--  * accessory_families.made_to_order: "stoksuz ana ürün". Açıkken bu ürüne eklenen her varyant stoksuz (is_service) olur.
--  * phone_models: sitedeki model bulucunun telefon listesi (marka, model). CepOS › Web Sitesi'nden düzenlenir.

alter table public.accessory_families add column if not exists option_names text[];
create or replace function public._acc_option_names_ok(p text[])
returns boolean language sql immutable as $$
  select p is null or (cardinality(p) between 2 and 3
    and coalesce((select bool_and(x is not null and char_length(trim(x)) between 1 and 20) from unnest(p) x), false))
$$;
alter table public.accessory_families drop constraint if exists accessory_families_option_names_chk;
alter table public.accessory_families add constraint accessory_families_option_names_chk check (public._acc_option_names_ok(option_names));

alter table public.accessory_families add column if not exists made_to_order boolean not null default false;

-- Stoksuz ana ürüne eklenen varyant stoksuz başlar (yalnız made_to_order açık ailelerde çalışır)
create or replace function public.acc_mto_ins_trg()
returns trigger language plpgsql set search_path to 'public' as $$
begin
  if new.family_id is not null and exists (select 1 from accessory_families where id = new.family_id and made_to_order) then
    new.is_service := true; new.min_stock := 0;
  end if;
  return new;
end $$;
drop trigger if exists acc_mto_ins on public.accessories;
create trigger acc_mto_ins before insert on public.accessories for each row execute function public.acc_mto_ins_trg();

-- Ana ürünün seçenek adları ve stoksuz ayarı (CepOS › Aksesuarlar › Ana ürünü düzenle)
create or replace function public.set_accessory_family_options(p_family uuid, p_names text[], p_made_to_order boolean)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_names text[];
begin
  if not has_perm('manage_accessories') then raise exception 'Ürün düzenleme yetkiniz yok'; end if;
  select array_agg(trim(x) order by o) into v_names from unnest(p_names) with ordinality t(x, o) where coalesce(trim(x), '') <> '';
  if v_names is not null and not _acc_option_names_ok(v_names) then raise exception 'Seçenek adı 2 ya da 3 tane olmalı, her biri en çok 20 harf'; end if;
  update accessory_families set option_names = v_names, made_to_order = coalesce(p_made_to_order, false) where id = p_family;
  if not found then raise exception 'Ana ürün bulunamadı'; end if;
  if coalesce(p_made_to_order, false) then
    if exists (select 1 from accessories where family_id = p_family and not is_service and stock_qty <> 0) then
      raise exception 'Stokta varyant varken stoksuz yapılamaz (önce stokları sıfırlayın)';
    end if;
    update accessories set is_service = true where family_id = p_family and not is_service;
  else
    update accessories set is_service = false where family_id = p_family and is_service;
  end if;
end $$;
revoke all on function public.set_accessory_family_options(uuid, text[], boolean) from public, anon;
grant execute on function public.set_accessory_family_options(uuid, text[], boolean) to authenticated, service_role;

create table if not exists public.phone_models (
  id uuid primary key default gen_random_uuid(),
  brand text not null check (char_length(trim(brand)) between 2 and 30),
  model text not null check (char_length(trim(model)) between 1 and 60),
  sort integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists phone_models_bm_uq on public.phone_models (lower(brand), lower(model));

alter table public.phone_models enable row level security;
revoke all on public.phone_models from anon;
grant select, insert, update, delete on public.phone_models to authenticated;
drop policy if exists phone_models_sel on public.phone_models;
create policy phone_models_sel on public.phone_models for select to authenticated using (is_active_user());
drop policy if exists phone_models_mod on public.phone_models;
create policy phone_models_mod on public.phone_models for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));

-- Model bulucu için herkese açık liste (yalnız açık modeller)
create or replace function public.phone_models_public()
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce(jsonb_agg(jsonb_build_object('brand', brand, 'model', model) order by brand, sort, model), '[]'::jsonb)
  from phone_models where active
$$;
revoke all on function public.phone_models_public() from public;
grant execute on function public.phone_models_public() to anon, authenticated, service_role;

-- 203'teki katalog: stoksuz varyantlar da görünür; varyantlı ürün bilgisi eklendi (yalnız yeni alanlar)
create or replace function public.accessory_catalog_public(p jsonb default '{}'::jsonb)
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce(jsonb_agg(x order by (x ->> 'featured')::boolean desc, (x ->> 'sort')::int, x ->> 'title'), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', a.id, 'title', coalesce(c.title, a.name), 'category', a.category, 'variant', a.variant_label,
      'price', a.sale_price, 'in_stock', a.is_service or a.stock_qty > 0, 'description', c.description, 'highlights', to_jsonb(c.highlights),
      'featured', c.featured, 'sort', c.sort, 'universal', c.universal,
      'family_id', a.family_id, 'family', f.name, 'options', to_jsonb(f.option_names), 'made_to_order', a.is_service,
      'models', coalesce((select jsonb_agg(jsonb_build_object('brand', m.brand, 'model', m.model) order by m.brand, m.model)
                            from accessory_models m where m.accessory_id = a.id), '[]'::jsonb),
      'photos', coalesce((select jsonb_agg(ph.path order by ph.sort, ph.created_at) from accessory_catalog_photos ph where ph.accessory_id = a.id), '[]'::jsonb)
    ) x
    from accessories a join accessory_catalog c on c.accessory_id = a.id
    left join accessory_families f on f.id = a.family_id
    where c.published and a.active and (not a.is_service or a.family_id is not null) and a.sale_price is not null
      and (nullif(p ->> 'category', '') is null or a.category = p ->> 'category')
      and _site_acc_fits(a.id, nullif(p ->> 'brand', ''), nullif(p ->> 'model', ''))
  ) t
$$;

-- 211'deki puan önizlemesi: stoksuz varyantlar da sitede satıldığı için puanı hesaplanır
create or replace function public.site_points_preview(p_kind text, p_id uuid)
returns jsonb
language plpgsql stable security definer set search_path to 'public'
as $$
declare r jsonb := _ly_rules(); v_price numeric; v_pct numeric; v_owner text; v_svc boolean; v_pts numeric;
begin
  if not _ly_on() then return jsonb_build_object('on', false, 'points', null); end if;
  if p_kind = 'cihaz' then
    select case when coalesce((_ctl_rules() ->> 'show_price')::boolean, true) and ci.show_price then coalesce(ci.price, p.target_price) end, p.owner
      into v_price, v_owner
      from catalog_items ci join products p on p.id = ci.product_id
     where ci.product_id = p_id and ci.published and p.status in ('stokta', 'rezerve') and p.item_kind = 'cihaz'
       and coalesce((_ctl_rules() ->> 'on')::boolean, false);
    if v_price is null then return jsonb_build_object('on', true, 'points', null); end if;
    if v_owner = 'konsinye' and not coalesce((r ->> 'kons')::boolean, true) then return jsonb_build_object('on', true, 'points', null); end if;
    if _ly_in('haric', 'cihaz', p_id) then return jsonb_build_object('on', true, 'points', null); end if;
    v_pct := _ly_n(r, 'pct_dev');
  elsif p_kind = 'aksesuar' then
    select a.sale_price, a.is_service into v_price, v_svc
      from accessories a join accessory_catalog c on c.accessory_id = a.id
     where a.id = p_id and c.published and a.active and (not a.is_service or a.family_id is not null);
    if v_price is null then return jsonb_build_object('on', true, 'points', null); end if;
    if _ly_in('haric', 'aksesuar', p_id) then return jsonb_build_object('on', true, 'points', null); end if;
    v_pct := case when v_svc then _ly_n(r, 'pct_svc') else _ly_n(r, 'pct_acc') end;
  else
    return jsonb_build_object('on', true, 'points', null);
  end if;
  if r ->> 'mode' = 'sabit' then
    v_pts := case when _ly_n(r, 'fix_amount') > 0 then floor(v_price / _ly_n(r, 'fix_amount')) * _ly_n(r, 'fix_points') else 0 end;
  else
    v_pts := floor(v_price * v_pct / 100);
  end if;
  return jsonb_build_object('on', true, 'points', case when v_pts > 0 then v_pts::int end);
end $$;

-- CepOS ekranı bu işaretle seçenek adı, stoksuz ana ürün ve Telefon modelleri ekranını gösterir
insert into public.app_settings (key, value) values ('site_model_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (218, '218_site_kaplama_secenek_model.sql') on conflict (num) do nothing;
