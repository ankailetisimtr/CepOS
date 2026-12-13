-- 212 · İndirim kodları, mağazada ödeme, site ödeme ayarları  (sahip kararları, 13.12.2026)
-- Yalnız ekleme ve henüz canlıya uygulanmamış site fonksiyonlarının yeni sürümü:
--   * web_coupons: CepOS › Web Sitesi › İndirim kodları. Kod tüm ürünlerde geçer, siparişte tek kod,
--     sadakat puanıyla birlikte kullanılabilir (önce kod indirimi, kalan tutara puan).
--   * web_orders: indirim kodu alanları; ödeme şekline 'magaza' (mağazada ödeme) eklenir.
--   * Köprü (_web_order_to_sale, 208'deki sürüm + iki ekleme): indirim kodu tutarı ürün kalemlerine dağıtılır;
--     mağazada ödenen siparişte satış personelin seçtiği ödeme şekliyle (nakit / POS / havale) yazılır.
--   * web_order_store_paid: personel "Mağazada ödendi" der.
--   * site_staff_check: indirim verme yetkisini de bildirir (kodlu sipariş için Web Sitesi personelinde gerekir).
--   * Site ayarlarının varsayılanları: havale bekleme 60 dk, mağazada ödeme bekleme 24 saat, ücretsiz kargo eşiği 500 ₺.
--     Havale hesap bilgisi (IBAN, hesap adı) burada YOK: CepOS ekranından girilir.
-- Mevcut mağaza tabloları, fonksiyonları ve ekranları değişmez.

-- İndirim kodları
create table if not exists public.web_coupons (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z0-9][A-Z0-9_-]{2,29}$'),
  kind text not null check (kind in ('yuzde', 'tutar')),
  value numeric(12, 2) not null check (value > 0),
  min_total numeric(12, 2) not null default 0 check (min_total >= 0),
  starts_at timestamptz,
  ends_at timestamptz,
  max_uses integer check (max_uses is null or max_uses between 1 and 100000),
  active boolean not null default true,
  note text check (note is null or char_length(note) <= 200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid() references public.profiles (id) on delete set null,
  check (kind <> 'yuzde' or value <= 100),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
alter table public.web_coupons enable row level security;
revoke all on public.web_coupons from anon;
grant select, insert, update, delete on public.web_coupons to authenticated;
drop policy if exists web_coupons_sel on public.web_coupons;
drop policy if exists web_coupons_mod on public.web_coupons;
create policy web_coupons_sel on public.web_coupons for select to authenticated
  using (is_active_user() and (has_perm('manage_site') or has_perm('manage_site_orders')));
create policy web_coupons_mod on public.web_coupons for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));

-- Siparişte indirim kodu ve mağazada ödeme
alter table public.web_orders add column if not exists coupon_id uuid references public.web_coupons (id) on delete set null;
alter table public.web_orders add column if not exists coupon_code text;
alter table public.web_orders drop constraint if exists web_orders_pay_method_check;
alter table public.web_orders add constraint web_orders_pay_method_check check (pay_method in ('kart', 'havale', 'magaza'));
alter table public.web_orders drop constraint if exists web_orders_magaza_check;
alter table public.web_orders add constraint web_orders_magaza_check check (pay_method <> 'magaza' or delivery = 'magaza');
create index if not exists web_orders_coupon_idx on public.web_orders (coupon_id);

-- Kodu doğrular ve indirimi hesaplar. p_total: ürünler toplamı (paket indirimi düşülmüş, kargo ve puan hariç).
-- Kullanım sayısına iptal edilmemiş siparişler girer. Yalnız site sunucusu çağırır.
create or replace function public.web_coupon_check(p_code text, p_total numeric)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare c web_coupons; v_used int; v_disc numeric;
begin
  -- Türkçe harfler kodda yok: müşteri "kış50" yazsa da KIS50 bulunur
  select * into c from web_coupons where code = upper(translate(replace(trim(coalesce(p_code, '')), ' ', ''), 'çğışöüÇĞİŞÖÜ', 'cgisouCGISOU'));
  if c.id is null or not c.active then return jsonb_build_object('ok', false, 'err', 'Bu indirim kodu geçerli değil'); end if;
  if c.starts_at is not null and now() < c.starts_at then return jsonb_build_object('ok', false, 'err', 'Bu indirim kodu henüz başlamadı'); end if;
  if c.ends_at is not null and now() >= c.ends_at then return jsonb_build_object('ok', false, 'err', 'Bu indirim kodunun süresi doldu'); end if;
  if c.max_uses is not null then
    select count(*) into v_used from web_orders where coupon_id = c.id and status <> 'iptal';
    if v_used >= c.max_uses then return jsonb_build_object('ok', false, 'err', 'Bu indirim kodunun kullanım sınırı doldu'); end if;
  end if;
  if coalesce(p_total, 0) < c.min_total then
    return jsonb_build_object('ok', false, 'err', 'Bu kod ' || to_char(c.min_total, 'FM999G999G990') || ' ₺ ve üzeri alışverişte geçerli'); end if;
  v_disc := least(p_total, round(case c.kind when 'yuzde' then p_total * c.value / 100 else c.value end, 2));
  return jsonb_build_object('ok', true, 'id', c.id, 'code', c.code, 'kind', c.kind, 'value', c.value, 'discount', v_disc);
end $$;

-- Köprü: 208'deki sürüm + indirim kodu dağıtımı + mağazada ödeme şekli
create or replace function public._web_order_to_sale(p_order uuid, p_pay jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare
  o web_orders; l web_order_lines; c web_order_lines; k protection_packages; wp warranty_packages; h stock_holds; ph site_point_holds;
  v_method text := p_pay ->> 'method'; v_amount numeric := (p_pay ->> 'amount')::numeric;
  v_pay_as text := nullif(p_pay ->> 'pay_as', '');
  v_items jsonb := '[]'; v_accs jsonb := '[]'; v_bundles jsonb := '[]'; v_ws jsonb := '[]';
  v_net numeric := 0; v_tot numeric; v_exp numeric; v_left numeric; v_bn numeric; v_n int; v_i int;
  v_sale jsonb; v_ly jsonb; v_res jsonb; v_sale_id uuid; v_has_ly boolean; v_prev jsonb; v_staff uuid; v_proxy uuid;
  v_ship uuid; v_days int; v_av timestamptz; v_base numeric; v_pts numeric; v_x jsonb; v_arr jsonb; v_last int; v_cnt int;
begin
  select * into o from web_orders where id = p_order for update;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.sale_id is not null then raise exception 'Bu sipariş zaten satışa çevrildi'; end if;
  if o.status not in ('odeme_bekliyor', 'odendi') then raise exception 'Sipariş durumu uygun değil (%)', o.status; end if;
  if v_method is distinct from o.pay_method then raise exception 'Ödeme şekli siparişle uyuşmuyor'; end if;
  if o.pay_method = 'magaza' and v_pay_as is distinct from 'nakit' and v_pay_as is distinct from 'pos' and v_pay_as is distinct from 'havale' then
    raise exception 'Mağazada ödemenin şeklini seçin (nakit, kart ya da havale)'; end if;
  if v_amount is null or abs(v_amount - o.total) > 0.01 then raise exception 'Ödenen tutar (%) sipariş tutarına (%) eşit değil', v_amount, o.total; end if;
  if o.contact_id is null then raise exception 'Siparişte müşteri yok'; end if;
  if o.points_used > 0 then
    select * into ph from site_point_holds where order_id = o.id and status = 'aktif';
    if ph.id is null or ph.points <> o.points_used then raise exception 'Siparişteki puan ayırması bulunamadı'; end if;
    if o.member_id is null or not _ly_on() then raise exception 'Puan kullanılan siparişte sadakat programı kapalı ya da üye yok'; end if;
  end if;

  for h in select * from stock_holds where order_id = o.id and status = 'aktif' for update loop
    if h.product_id is not null then update products set status = 'stokta' where id = h.product_id and status = 'rezerve';
    else perform acc_stock_change(h.accessory_id, h.qty); end if;
    update stock_holds set status = 'satisa_dondu', released_at = now(), reason = 'satış' where id = h.id;
  end loop;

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

  -- İndirim kodu: ürün kalemlerine net tutar oranında dağıtılır (kargo hariç), kasadaki gibi kalem indirimi olur
  if o.discount > 0 then
    if o.discount > v_net + 0.001 then raise exception 'İndirim (%) ürün toplamından (%) büyük', o.discount, v_net; end if;
    v_base := v_net; v_left := o.discount;
    v_cnt := jsonb_array_length(v_items) + jsonb_array_length(v_accs);
    v_i := 0;
    v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_items) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left else round(o.discount * ((v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_items := v_arr; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_accs) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left
                    else round(o.discount * ((v_x ->> 'qty')::int * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_accs := v_arr;
    v_net := v_net - o.discount;
  end if;

  -- Puan indirimi: ürün kalemlerine net tutar oranında dağıtılır (kargo hariç), kasadaki gibi kalem indirimi olur
  if o.points_used > 0 then
    v_base := v_net; v_left := o.points_used;
    v_cnt := jsonb_array_length(v_items) + jsonb_array_length(v_accs);
    v_i := 0;
    v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_items) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left else round(o.points_used * ((v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_items := v_arr; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_accs) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left
                    else round(o.points_used * ((v_x ->> 'qty')::int * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_accs := v_arr;
    v_net := v_net - o.points_used;
  end if;

  if o.shipping_fee > 0 then
    v_ship := nullif(_site_setting('kargo_hizmet_id') #>> '{}', '')::uuid;
    if v_ship is null or not exists (select 1 from accessories where id = v_ship and is_service and active) then
      raise exception 'Kargo ücreti için hizmet ürünü tanımlı değil (site ayarı: kargo_hizmet_id)'; end if;
    v_accs := v_accs || jsonb_build_object('accessory_id', v_ship, 'qty', 1, 'price', o.shipping_fee, 'discount', 0);
    v_net := v_net + o.shipping_fee;
  end if;

  if abs(v_net - o.total) > 0.01 then raise exception 'Sipariş tutarı (%) kalemlerle (%) uyuşmuyor; fiyat ya da paket değişmiş olabilir', o.total, v_net; end if;

  v_prev := _site_as_web(); v_staff := (v_prev ->> 'staff')::uuid;
  v_sale := jsonb_build_object('customer', o.contact_id, 'items', v_items, 'accessories', v_accs, 'trade_ins', '[]'::jsonb,
    'payments', jsonb_build_array(jsonb_build_object('method', case when o.pay_method = 'magaza' then v_pay_as else 'havale' end, 'amount', o.total)),
    'note', 'Web sitesi · ' || o.order_no, 'staff', v_staff, 'sold_at', now());

  if not has_perm('make_sale') then raise exception 'Web Sitesi personelinin satış yetkisi yok (make_sale)'; end if;
  if jsonb_array_length(v_ws) > 0 and not has_perm('warranty_use') then raise exception 'Web Sitesi personelinin garanti satma yetkisi yok (warranty_use)'; end if;
  if o.discount > 0 and not has_perm('give_discount') then raise exception 'Web Sitesi personelinin indirim verme yetkisi yok (give_discount); indirim kodlu siparişler için gerekli'; end if;
  v_has_ly := o.member_id is not null and _ly_on();
  if v_has_ly then
    v_ly := jsonb_build_object('member', o.member_id, 'use_points', o.points_used, 'sale', v_sale);
    if o.points_used > 0 then
      -- ayrılan puanı geri koy; loyalty_sale kendi kurallarıyla yeniden harcar (müşterinin SMS doğrulaması sitede yapıldı)
      perform _site_points_release(o.id, 'kesinlesti');
      v_proxy := _site_otp_proxy((select phone from loyalty_members where id = o.member_id), 'kullanim', v_staff, ph.otp_id, o.member_id);
      v_ly := v_ly || jsonb_build_object('otp', v_proxy);
    end if;
  end if;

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

  perform _site_unas(v_prev);
  v_sale_id := (v_res ->> 'id')::uuid;

  update sales set channel = 'site', web_order_id = o.id where id = v_sale_id;
  if o.pay_method = 'kart' then
    update sale_payments set method = 'paytr' where sale_id = v_sale_id;
    update cash_entries set account = 'paytr', note = note || ' · PayTR' where ref_table = 'sales' and ref_id = v_sale_id and type = 'satis';
  end if;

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


-- Ayarlar ekranı: Web Sitesi personeli (209'daki sürüm + indirim verme yetkisi)
create or replace function public.site_staff_check()
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v uuid := nullif(_site_setting('web_staff_id') #>> '{}', '')::uuid; pr profiles;
begin
  if not (is_active_user() and (has_perm('manage_site') or has_perm('manage_site_orders'))) then raise exception 'Yetkiniz yok'; end if;
  select * into pr from profiles where id = v;
  if pr.id is null then return jsonb_build_object('set', false); end if;
  return jsonb_build_object('set', true, 'name', pr.full_name, 'active', pr.active, 'role', pr.role,
    'make_sale', pr.role = 'owner' or coalesce((select allowed from role_permissions where role = pr.role and permission = 'make_sale'), false),
    'warranty_use', pr.role = 'owner' or coalesce((select allowed from role_permissions where role = pr.role and permission = 'warranty_use'), false),
    'give_discount', pr.role = 'owner' or coalesce((select allowed from role_permissions where role = pr.role and permission = 'give_discount'), false),
    'commission', coalesce((select commission_rate from staff_settings where profile_id = pr.id), 0),
    'mfa', exists (select 1 from auth.mfa_factors f where f.user_id = pr.id and f.status::text = 'verified'));
end $$;

-- Personel: mağazada ödenecek siparişin ödemesi alındı. p_pay_as: nakit | pos | havale
create or replace function public.web_order_store_paid(p_order uuid, p_pay_as text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare o web_orders;
begin
  if not (is_active_user() and has_perm('manage_site_orders')) then raise exception 'Site siparişlerini yönetme yetkiniz yok'; end if;
  if not has_perm('make_sale') then raise exception 'Satış yapma yetkiniz yok'; end if;
  select * into o from web_orders where id = p_order;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.pay_method <> 'magaza' then raise exception 'Bu sipariş mağazada ödenecek bir sipariş değil'; end if;
  if o.status <> 'odeme_bekliyor' then raise exception 'Sipariş ödeme beklemiyor (%)', o.status; end if;
  if p_pay_as not in ('nakit', 'pos', 'havale') then raise exception 'Ödeme şeklini seçin'; end if;
  return web_order_paid(p_order, jsonb_build_object('method', 'magaza', 'pay_as', p_pay_as, 'amount', o.total,
                        'actor', coalesce((select full_name from profiles where id = auth.uid()), 'personel')));
end $$;

-- Bildirim: mağazada ödenecek sipariş geldi (havale bildirimiyle aynı yapı; 209'daki sürüm + bir dal)
create or replace function public.web_order_notify_trg()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
begin
  if tg_op = 'INSERT' then
    if new.pay_method = 'havale' then
      perform _notify_all('satis', 'Site siparişi · havale bekleniyor · ' || new.order_no,
        coalesce(new.customer ->> 'name', 'Müşteri') || ' · ' || to_char(new.total, 'FM999999990.00') || ' ₺', 'web_orders', new.id, 'normal', null);
    elsif new.pay_method = 'magaza' then
      perform _notify_all('satis', 'Site siparişi · mağazada ödenecek · ' || new.order_no,
        coalesce(new.customer ->> 'name', 'Müşteri') || ' · ' || to_char(new.total, 'FM999999990.00') || ' ₺ · ürünler ayrıldı', 'web_orders', new.id, 'normal', null);
    end if;
  elsif new.status = 'odendi' and old.status is distinct from 'odendi' then
    if new.sale_id is null then
      perform _notify_all('satis', 'Site siparişi satışa çevrilemedi · ' || new.order_no,
        'Para alındı; Web Sitesi › Siparişler''den kontrol edin', 'web_orders', new.id, 'acil', null);
    elsif new.pay_method <> 'magaza' then
      perform _notify_all('satis', 'Yeni site siparişi · ' || new.order_no,
        coalesce(new.customer ->> 'name', 'Müşteri') || ' · ' || to_char(new.total, 'FM999999990.00') || ' ₺ · ' || case new.delivery when 'magaza' then 'mağazadan teslim' else 'kargo' end,
        'web_orders', new.id, 'normal', null);
    end if;
  end if;
  return null;
exception when others then
  raise warning 'Bildirim oluşturulamadı (%): %', tg_name, sqlerrm;   -- bildirim hatası işlemi durdurmaz
  return null;
end $$;

-- Site ayarlarının varsayılanları (varsa dokunulmaz)
insert into public.site_settings (key, value) values
  ('havale_bekleme_dk', '60'), ('magaza_bekleme_saat', '24'), ('kargo_ucretsiz_esik', '500')
on conflict (key) do nothing;

revoke all on function public.web_coupon_check(text, numeric) from public, anon, authenticated;
grant execute on function public.web_coupon_check(text, numeric) to service_role;
revoke all on function public._web_order_to_sale(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.web_order_store_paid(uuid, text) from public, anon;
grant execute on function public.web_order_store_paid(uuid, text) to authenticated;
revoke all on function public.web_order_notify_trg() from public, anon, authenticated;

-- CepOS ekranı bu işaretle indirim kodları ve mağazada ödeme bölümlerini gösterir
insert into public.app_settings (key, value) values ('site_kod_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (212, '212_site_kod_magaza.sql') on conflict (num) do nothing;
