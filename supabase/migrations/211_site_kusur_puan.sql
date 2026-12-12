-- 211 · Sitede kusur haritası ve "bu üründen X puan kazan" yazısı
-- Yalnız ekleme: catalog_items'a yeni sütun (varsayılan boş liste), iki yeni okuma fonksiyonu.
-- Mevcut tablo, fonksiyon ve kuralların davranışı değişmez (catalog_public dahil).

-- Kusur notu biçimi: [{ "y": "on" | "arka" | "yan", "t": "kısa başlık", "n": "isteğe bağlı not" }], en çok 10 satır.
create or replace function public._site_kusur_ok(d jsonb)
returns boolean language sql immutable as $$
  select jsonb_typeof(d) = 'array' and jsonb_array_length(d) <= 10
     and not exists (
       select 1 from jsonb_array_elements(d) e
        where jsonb_typeof(e) <> 'object'
           or coalesce(e ->> 'y', '') not in ('on', 'arka', 'yan')
           or char_length(coalesce(btrim(e ->> 't'), '')) not between 1 and 80
           or char_length(coalesce(e ->> 'n', '')) > 200
           or (select count(*) from jsonb_object_keys(e) k where k not in ('y', 't', 'n')) > 0)
$$;

alter table public.catalog_items add column if not exists defects jsonb not null default '[]'::jsonb;
alter table public.catalog_items drop constraint if exists catalog_items_defects_check;
alter table public.catalog_items add constraint catalog_items_defects_check check (public._site_kusur_ok(defects));
comment on column public.catalog_items.defects is
  'Sitede kusur haritası: [{y: on|arka|yan, t: kusur, n: not}], en çok 10. Boşsa sitede gösterilmez.';

-- Yayındaki cihazın kusur notları (katalog açık, cihaz stokta ya da rezerve)
create or replace function public.site_device_defects_public(p_product uuid)
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select coalesce((
    select ci.defects
      from catalog_items ci join products p on p.id = ci.product_id
     where ci.product_id = p_product and ci.published and p.status in ('stokta', 'rezerve') and p.item_kind = 'cihaz'
       and coalesce((_ctl_rules() ->> 'on')::boolean, false)), '[]'::jsonb)
$$;

-- Bu ürün tek başına alınınca kazanılacak sadakat puanı.
-- loyalty_sale'deki kazanım hesabıyla aynı: yüzde / sabit kural, "puan dışı" listesi, konsinye ayarı.
-- Fişe bağlı durumlar (günlük sınır, askıdaki üyelik, personel numarası) burada bilinemez.
-- Dönüş: {on: program açık mı, points: puan ya da null (ürün puan dışı / fiyat gizli / ürün yayında değil)}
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
     where a.id = p_id and c.published and a.active and not a.is_service;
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

revoke all on function public.site_device_defects_public(uuid) from public;
revoke all on function public.site_points_preview(text, uuid) from public;
grant execute on function public.site_device_defects_public(uuid) to anon, authenticated, service_role;
grant execute on function public.site_points_preview(text, uuid) to anon, authenticated, service_role;

-- CepOS ekranı bu işaretle kusur notu alanını gösterir
insert into public.app_settings (key, value) values ('site_kusur_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (211, '211_site_kusur_puan.sql') on conflict (num) do nothing;
