-- 204 · Koruma paketlerinde kanal + sitenin paket ve garanti okuması  (E4)
-- protection_packages'a yalnız yeni sütun eklenir (varsayılan 'magaza': mevcut paketler aynen kalır).
-- NOT: Mağaza kasası paket listesini kanal ayırt etmeden gösterir. Site paketleri ('site') mağazada
--      görünmesin diye kasadaki listeye kanal filtresi E11 (CepOS Web Sitesi bölümü) ile eklenecek.
--      Bu yüzden site paketleri ('site') ancak o filtre yayına girdikten sonra oluşturulmalı.

alter table public.protection_packages add column if not exists channel text not null default 'magaza';
alter table public.protection_packages drop constraint if exists protection_packages_channel_check;
alter table public.protection_packages add constraint protection_packages_channel_check check (channel in ('magaza', 'site', 'ikisi'));

-- Sitenin göreceği paketler, seçilen telefon modeline göre doldurulmuş yuvalarla.
-- Her yuva için modele uyan ve stokta olan adaylar; ilk aday varsayılan.
-- Zorunlu bir yuvada aday yoksa paket bu model için satışa kapalıdır (available=false).
-- Üstü çizili fiyat = varsayılan ürünlerin güncel tekil fiyatları toplamı.
create or replace function public.site_packages_public(p_brand text default null, p_model text default null)
returns jsonb
language plpgsql stable security definer set search_path to 'public'
as $$
declare k protection_packages; sl protection_slots; v_out jsonb := '[]'; v_slots jsonb; v_cands jsonb; v_list numeric; v_ok boolean; v_price numeric;
begin
  if not _k_on() then return jsonb_build_object('on', false, 'packages', '[]'::jsonb); end if;
  for k in select * from protection_packages where channel in ('site', 'ikisi') and active
             and (valid_from is null or valid_from <= local_date(now())) and (valid_to is null or valid_to >= local_date(now()))
           order by sort, name loop
    v_slots := '[]'; v_list := 0; v_ok := true;
    for sl in select * from protection_slots where package_id = k.id order by sort, name loop
      select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', coalesce(c.title, a.name), 'price', a.sale_price) order by a.sale_price, a.name), '[]'::jsonb)
        into v_cands
        from accessories a left join accessory_catalog c on c.accessory_id = a.id
       where a.active and not a.is_service and a.sale_price is not null and a.stock_qty >= sl.qty
         and _site_acc_fits(a.id, p_brand, p_model)
         and exists (select 1 from protection_slot_items i where i.slot_id = sl.id
                      and ((i.ref_type = 'aksesuar' and i.ref = a.id::text) or (i.ref_type = 'acc_kategori' and i.ref = a.category)));
      if jsonb_array_length(v_cands) = 0 then
        if sl.required then v_ok := false; end if;
      elsif sl.required then
        v_list := v_list + (v_cands -> 0 ->> 'price')::numeric * sl.qty;
      end if;
      v_slots := v_slots || jsonb_build_object('id', sl.id, 'name', sl.name, 'qty', sl.qty, 'required', sl.required, 'options', v_cands);
    end loop;
    v_price := case k.disc_type when 'fiyat' then k.disc_value
                                when 'yuzde' then round(v_list * (1 - k.disc_value / 100), 2)
                                else greatest(v_list - k.disc_value, 0) end;
    v_out := v_out || jsonb_build_object(
      'id', k.id, 'code', k.code, 'name', k.name, 'description', k.description, 'sort', k.sort,
      'available', v_ok and p_model is not null, 'list_price', v_list, 'price', v_price,
      'needs_model', p_model is null, 'slots', v_slots);
  end loop;
  return jsonb_build_object('on', true, 'packages', v_out);
end $$;

-- Sitenin göreceği Ömür Boyu Garanti paketleri (fiyat, hizmet ürününün satış fiyatından)
create or replace function public.site_warranty_packages_public()
returns jsonb
language sql stable security definer set search_path to 'public'
as $$
  select jsonb_build_object('on', _w_on(), 'packages', coalesce(jsonb_agg(jsonb_build_object(
           'id', w.id, 'code', w.code, 'name', a.name, 'price', a.sale_price, 'parts', w.parts) order by w.sort, a.name), '[]'::jsonb))
    from warranty_packages w join accessories a on a.id = w.service_id
   where w.active and a.active and _w_on()
$$;

grant execute on function public.site_packages_public(text, text) to anon, authenticated, service_role;
grant execute on function public.site_warranty_packages_public() to anon, authenticated, service_role;

insert into public.schema_migrations (num, file) values (204, '204_site_paketler.sql') on conflict (num) do nothing;
