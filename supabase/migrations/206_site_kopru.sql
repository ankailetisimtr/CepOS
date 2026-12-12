-- 206 · Site siparişini CepOS satışına çeviren köprü  (E7)
-- Ödeme onaylanınca (PayTR bildirimi ya da personelin havale onayı) site sunucusu web_order_paid'i çağırır.
-- Köprü, satışı "Web Sitesi" personeli adına, kasanın kullandığı fonksiyonlarla AYNEN yazar:
--   complete_sale · protection_sale (paket) · warranty_sale (Ömür Boyu Garanti) · loyalty_sale (puan kazanımı)
-- Mevcut fonksiyonların hiçbiri değişmez. Satış sonrası yalnız sitenin kendi alanları doldurulur:
--   sales.channel = 'site', sales.web_order_id, kart ödemelerinde ödeme türü 'paytr'.

-- Site ayarları (yalnız personel görür; tarayıcıya gitmez)
create table if not exists public.site_settings (
  key text primary key check (key ~ '^[a-z][a-z0-9_]{1,39}$'),
  value jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references public.profiles (id) on delete set null
);
alter table public.site_settings enable row level security;
revoke all on public.site_settings from anon;
grant select, insert, update, delete on public.site_settings to authenticated;
create policy site_settings_sel on public.site_settings for select to authenticated using (is_active_user());
create policy site_settings_mod on public.site_settings for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));
comment on table public.site_settings is
  'Site ayarları. Köprünün kullandıkları: web_staff_id (Web Sitesi personeli), kargo_hizmet_id (kargo ücreti hizmet ürünü), puan_kargo_payi_gun (site puanı bekleme: 14 gün + bu kadar gün)';

create or replace function public._site_setting(p_key text)
returns jsonb language sql stable security definer set search_path to 'public'
as $$ select value from site_settings where key = p_key $$;
revoke all on function public._site_setting(text) from public, anon, authenticated;

-- PayTR'den gelen para bankaya birkaç gün sonra geçer: kasada ayrı bir "aktarım bekleyen" hesapta durur,
-- POS mutabakatına karışmaz. Para bankaya geçince Kasa'dan normal transferle aktarılır.
insert into public.cash_accounts (code, name, kind, sort, active)
select 'paytr', 'PayTR (aktarım bekleyen)', 'gecis', coalesce(max(sort), 0) + 1, true from public.cash_accounts
on conflict (code) do nothing;

-- Siteden gelen müşteriyi telefonla CepOS müşterisine eşler; yoksa yeni müşteri açar.
create or replace function public.web_contact_for(p_phone text, p_name text, p_email text default null)
returns uuid language plpgsql security definer set search_path to 'public'
as $$
declare v_key text := _c_phone_key(p_phone); v_id uuid;
begin
  if v_key is null or v_key !~ '^5\d{9}$' then raise exception 'Geçerli bir cep telefonu gerekli'; end if;
  if char_length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Ad soyad gerekli'; end if;
  select id into v_id from contacts where kind = 'musteri' and active and _c_phone_key(phone) = v_key order by created_at desc limit 1;
  if v_id is null then
    insert into contacts (kind, name, phone, email, customer_type, acq_channel, acq_source)
    values ('musteri', left(trim(p_name), 120), '0' || v_key, nullif(lower(trim(coalesce(p_email, ''))), ''), 'bireysel', 'internet', 'web')
    returning id into v_id;
  elsif nullif(trim(coalesce(p_email, '')), '') is not null then
    update contacts set email = lower(trim(p_email)) where id = v_id and email is null;
  end if;
  return v_id;
end $$;

-- Satışı yazan çekirdek. Hata olursa her şey geri alınır (web_order_paid yakalar).
create or replace function public._web_order_to_sale(p_order uuid, p_pay jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare
  o web_orders; l web_order_lines; c web_order_lines; k protection_packages; wp warranty_packages; h stock_holds;
  v_staff uuid := nullif(_site_setting('web_staff_id') #>> '{}', '')::uuid;
  v_method text := p_pay ->> 'method'; v_amount numeric := (p_pay ->> 'amount')::numeric;
  v_items jsonb := '[]'; v_accs jsonb := '[]'; v_bundles jsonb := '[]'; v_ws jsonb := '[]';
  v_net numeric := 0; v_tot numeric; v_exp numeric; v_left numeric; v_bn numeric; v_n int; v_i int;
  v_sale jsonb; v_ly jsonb; v_res jsonb; v_sale_id uuid; v_has_ly boolean; v_claims text; v_sub text;
  v_ship uuid; v_days int; v_av timestamptz;
begin
  select * into o from web_orders where id = p_order for update;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.sale_id is not null then raise exception 'Bu sipariş zaten satışa çevrildi'; end if;
  if o.status not in ('odeme_bekliyor', 'odendi') then raise exception 'Sipariş durumu uygun değil (%)', o.status; end if;
  if v_method is distinct from o.pay_method then raise exception 'Ödeme şekli siparişle uyuşmuyor'; end if;
  if v_amount is null or abs(v_amount - o.total) > 0.01 then raise exception 'Ödenen tutar (%) sipariş tutarına (%) eşit değil', v_amount, o.total; end if;
  if o.points_used > 0 then raise exception 'Sitede puan kullanımı henüz açık değil'; end if;
  if o.contact_id is null then raise exception 'Siparişte müşteri yok'; end if;
  if v_staff is null or not exists (select 1 from profiles where id = v_staff and active) then
    raise exception 'Web Sitesi personeli tanımlı değil ya da pasif (site ayarı: web_staff_id)'; end if;

  -- Ayrılan stoku satışa hazırla: cihaz yeniden 'stokta' (complete_sale satabilsin), aksesuar adedi geri (complete_sale düşecek)
  for h in select * from stock_holds where order_id = o.id and status = 'aktif' for update loop
    if h.product_id is not null then update products set status = 'stokta' where id = h.product_id and status = 'rezerve';
    else perform acc_stock_change(h.accessory_id, h.qty); end if;
    update stock_holds set status = 'satisa_dondu', released_at = now(), reason = 'satış' where id = h.id;
  end loop;

  -- Fiş kalemleri (sipariş anındaki fiyatlarla)
  for l in select * from web_order_lines where order_id = o.id and parent_id is null order by line_no loop
    if l.kind = 'cihaz' then
      v_items := v_items || jsonb_build_object('product_id', l.product_id, 'price', l.unit_price, 'discount', l.discount);
      v_net := v_net + l.unit_price - l.discount;
    elsif l.kind = 'aksesuar' then
      v_accs := v_accs || jsonb_build_object('accessory_id', l.accessory_id, 'qty', l.qty, 'price', l.unit_price, 'discount', l.discount);
      v_net := v_net + l.qty * l.unit_price - l.discount;
    elsif l.kind = 'garanti' then
      select * into wp from warranty_packages where id = l.warranty_package_id;
      if wp.id is null then raise exception 'Garanti paketi bulunamadı'; end if;
      v_accs := v_accs || jsonb_build_object('accessory_id', wp.service_id, 'qty', 1, 'price', l.unit_price, 'discount', l.discount);
      v_ws := v_ws || jsonb_build_object('package_id', wp.id, 'imei', l.meta ->> 'imei', 'imei2', l.meta ->> 'imei2', 'device', l.meta ->> 'device',
                                         'parts', coalesce(l.meta -> 'parts', '[]'), 'mats', coalesce(l.meta -> 'mats', '{}'));
      v_net := v_net + l.unit_price - l.discount;
    elsif l.kind = 'paket' then
      -- Paket indirimi, kasadaki gibi hesaplanır ve ürünlere liste fiyatı oranında dağıtılır
      select * into k from protection_packages where id = l.package_id;
      if k.id is null then raise exception 'Koruma paketi bulunamadı'; end if;
      select coalesce(sum(qty * unit_price), 0), count(*) into v_tot, v_n from web_order_lines where parent_id = l.id;
      v_exp := _k_calc(k.disc_type, k.disc_value, v_tot); v_left := v_exp; v_i := 0;
      for c in select * from web_order_lines where parent_id = l.id order by line_no loop
        v_i := v_i + 1;
        v_bn := case when v_i = v_n then v_left else round(v_exp * (c.qty * c.unit_price) / nullif(v_tot, 0), 2) end;
        v_left := v_left - v_bn;
        v_accs := v_accs || jsonb_build_object('accessory_id', c.accessory_id, 'qty', c.qty, 'price', c.unit_price, 'discount', v_bn, 'bn', v_bn,
                                               'kb', jsonb_build_object('k', l.id::text, 'slot', c.meta ->> 'slot'));
        v_net := v_net + c.qty * c.unit_price - v_bn;
      end loop;
      v_bundles := v_bundles || jsonb_build_object('k', l.id::text, 'package_id', k.id);
    end if;
  end loop;

  -- Kargo ücreti, CepOS'taki "kargo" hizmet ürünüyle fişe girer
  if o.shipping_fee > 0 then
    v_ship := nullif(_site_setting('kargo_hizmet_id') #>> '{}', '')::uuid;
    if v_ship is null or not exists (select 1 from accessories where id = v_ship and is_service and active) then
      raise exception 'Kargo ücreti için hizmet ürünü tanımlı değil (site ayarı: kargo_hizmet_id)'; end if;
    v_accs := v_accs || jsonb_build_object('accessory_id', v_ship, 'qty', 1, 'price', o.shipping_fee, 'discount', 0);
    v_net := v_net + o.shipping_fee;
  end if;

  if abs(v_net - o.total) > 0.01 then raise exception 'Sipariş tutarı (%) kalemlerle (%) uyuşmuyor; fiyat ya da paket değişmiş olabilir', o.total, v_net; end if;

  v_sale := jsonb_build_object('customer', o.contact_id, 'items', v_items, 'accessories', v_accs, 'trade_ins', '[]'::jsonb,
    -- complete_sale ödeme türü olarak paytr'yi tanımaz: banka türüyle yazılır, hemen ardından 'paytr'ye çevrilir
    'payments', jsonb_build_array(jsonb_build_object('method', 'havale', 'amount', o.total)),
    'note', 'Web sitesi · ' || o.order_no, 'staff', v_staff, 'sold_at', now());

  -- "Web Sitesi" personeli adına çalış (yalnız bu işlem süresince)
  v_claims := current_setting('request.jwt.claims', true); v_sub := current_setting('request.jwt.claim.sub', true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_staff, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  perform set_config('request.jwt.claim.sub', v_staff::text, true);

  if not has_perm('make_sale') then raise exception 'Web Sitesi personelinin satış yetkisi yok (make_sale)'; end if;
  if jsonb_array_length(v_ws) > 0 and not has_perm('warranty_use') then raise exception 'Web Sitesi personelinin garanti satma yetkisi yok (warranty_use)'; end if;
  v_has_ly := o.member_id is not null and _ly_on();
  if v_has_ly then v_ly := jsonb_build_object('member', o.member_id, 'use_points', 0, 'sale', v_sale); end if;

  if jsonb_array_length(v_bundles) > 0 then
    v_res := protection_sale(jsonb_build_object('bundles', v_bundles,
      'via', case when jsonb_array_length(v_ws) > 0 then 'warranty' when v_has_ly then 'loyalty' else 'complete' end,
      'payload', case when jsonb_array_length(v_ws) > 0 then
                        case when v_has_ly then jsonb_build_object('warranties', v_ws, 'loyalty', v_ly) else jsonb_build_object('warranties', v_ws, 'sale', v_sale) end
                      when v_has_ly then v_ly else v_sale end));
  elsif jsonb_array_length(v_ws) > 0 then
    v_res := warranty_sale(case when v_has_ly then jsonb_build_object('warranties', v_ws, 'loyalty', v_ly) else jsonb_build_object('warranties', v_ws, 'sale', v_sale) end);
  elsif v_has_ly then
    v_res := loyalty_sale(v_ly);
  else
    v_res := complete_sale(o.contact_id, v_items, '[]'::jsonb, v_sale -> 'payments', v_sale ->> 'note', v_staff, now(), v_accs);
  end if;

  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  v_sale_id := (v_res ->> 'id')::uuid;

  -- Sitenin kendi alanları
  update sales set channel = 'site', web_order_id = o.id where id = v_sale_id;
  if o.pay_method = 'kart' then
    update sale_payments set method = 'paytr' where sale_id = v_sale_id;
    update cash_entries set account = 'paytr', note = note || ' · PayTR' where ref_table = 'sales' and ref_id = v_sale_id and type = 'satis';
  end if;

  -- Site puanı: cayma hakkı için en az 14 gün + kargo payı sonra kullanılabilir
  if v_has_ly then
    v_days := 14 + coalesce(nullif(_site_setting('puan_kargo_payi_gun') #>> '{}', '')::int, 0);
    v_av := now() + make_interval(days => v_days);
    update loyalty_ledger set expires_at = case when expires_at is null then null else expires_at + (greatest(avail_at, v_av) - avail_at) end,
                              avail_at = greatest(avail_at, v_av)
     where sale_id = v_sale_id and kind in ('kazan', 'hosgeldin');
    update loyalty_rewards set avail_at = greatest(avail_at, v_av) where earned_sale = v_sale_id;
  end if;

  update web_orders set status = 'odendi', paid_at = coalesce(paid_at, now()), sale_id = v_sale_id,
                        paytr_oid = coalesce(paytr_oid, nullif(p_pay ->> 'paytr_oid', '')), updated_at = now()
   where id = o.id;
  insert into web_order_events (order_id, status_from, status_to, note, actor)
  values (o.id, o.status, 'odendi', 'Satışa çevrildi · ' || (v_res ->> 'sale_no'), coalesce(nullif(p_pay ->> 'actor', ''), 'site'));
  return jsonb_build_object('ok', true, 'sale_id', v_sale_id, 'sale_no', v_res ->> 'sale_no', 'total', (v_res ->> 'total')::numeric);
end $$;

-- Ödeme onaylandı: satışa çevir. Çevrilemezse para alınmış demektir: sipariş 'odendi' kalır,
-- satış bağlantısı boş kalır ve hata personelin görmesi için sipariş geçmişine yazılır.
create or replace function public.web_order_paid(p_order uuid, p_pay jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v jsonb; v_from text;
begin
  begin
    v := _web_order_to_sale(p_order, p_pay);
    return v;
  exception when others then
    select status into v_from from web_orders where id = p_order for update;
    if v_from is null then raise; end if;
    update web_orders set status = 'odendi', paid_at = coalesce(paid_at, now()),
                          paytr_oid = coalesce(paytr_oid, nullif(p_pay ->> 'paytr_oid', '')), updated_at = now()
     where id = p_order and sale_id is null and status in ('odeme_bekliyor', 'odendi');
    if found then
      update stock_holds set status = 'satisa_dondu', released_at = now(), reason = 'ödendi; satış bekliyor'
       where order_id = p_order and status = 'aktif';   -- ödenen ürün serbest kalmasın (cihaz rezerve kalır)
    end if;
    insert into web_order_events (order_id, status_from, status_to, note, actor)
    values (p_order, v_from, 'odendi', 'SATIŞA ÇEVRİLEMEDİ — personel kontrol etmeli: ' || left(sqlerrm, 300), coalesce(nullif(p_pay ->> 'actor', ''), 'site'));
    return jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
end $$;

revoke all on function public.web_contact_for(text, text, text) from public, anon, authenticated;
revoke all on function public._web_order_to_sale(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.web_order_paid(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.web_contact_for(text, text, text) to service_role;
grant execute on function public.web_order_paid(uuid, jsonb) to service_role;

insert into public.schema_migrations (num, file) values (206, '206_site_kopru.sql') on conflict (num) do nothing;
