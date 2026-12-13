-- 213 · Site siparişini tek seferde oluşturma  (E2 + E3, havale ve mağazada ödeme)
-- Yalnız ekleme: yeni fonksiyonlar ve henüz canlıya uygulanmamış köprünün yeni sürümü (indirim kodu koruma paketi kuralına uyar). Sipariş, satırları, indirim kodu ve stok ayırma tek işlemde yazılır;
-- biri olmazsa hiçbiri olmaz (yarım sipariş, boşa bildirim ya da boşta kalan ayırma kalmaz).
-- Yalnız site sunucusu (service role) çağırır. Fiyatları site sunucusu CepOS kataloğundan hesaplar;
-- köprü satışa çevirirken tutarı kalemlerle yeniden karşılaştırır.
--
-- İndirim kodunun geçtiği tutar: koruma paketleri, paket kuralında "ayrıca iskonto" kapalıysa hariç.
-- p_total: ürünler toplamı (paket fiyatıyla), p_pkg: bunun koruma paketlerinden gelen kısmı. Site sunucusu çağırır.
create or replace function public.web_coupon_quote(p_code text, p_total numeric, p_pkg numeric default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_base numeric := coalesce(p_total, 0) - case when coalesce((_k_rules() ->> 'stack_manual')::boolean, false) then 0 else coalesce(p_pkg, 0) end;
begin
  if v_base <= 0 and coalesce(p_total, 0) > 0 then
    return jsonb_build_object('ok', false, 'err', 'Bu indirim kodu koruma paketlerinde geçmez'); end if;
  return web_coupon_check(p_code, v_base);
end $$;

-- Köprü: 212'deki sürüm + iki düzeltme: indirim kodu koruma paketi ürünlerine paket kuralı izin vermiyorsa dağıtılmaz;
-- daha önce satışa çevrilemeyen siparişte "Yeniden dene" ayrılan ürünleri doğru açar.
create or replace function public._web_order_to_sale(p_order uuid, p_pay jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare
  o web_orders; l web_order_lines; c web_order_lines; k protection_packages; wp warranty_packages; h stock_holds; ph site_point_holds;
  v_method text := p_pay ->> 'method'; v_amount numeric := (p_pay ->> 'amount')::numeric;
  v_pay_as text := nullif(p_pay ->> 'pay_as', '');
  v_stk boolean := coalesce((_k_rules() ->> 'stack_manual')::boolean, false);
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

  -- Ayrılan ürünler satışa geçer. Daha önce satışa çevrilemeyen (ödenmiş) siparişin ayırmaları da ("ödendi; satış bekliyor")
  -- burada açılır; yoksa yeniden denemede cihaz "rezerve" kalır, aksesuar stoğu iki kez düşerdi.
  for h in select * from stock_holds where order_id = o.id
              and (status = 'aktif' or (status = 'satisa_dondu' and reason = 'ödendi; satış bekliyor')) for update loop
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

  -- İndirim kodu: ürün kalemlerine net tutar oranında dağıtılır (kargo hariç), kasadaki gibi kalem indirimi olur.
  -- Koruma paketi ürünleri, paket kuralında "ayrıca iskonto" (stack_manual) kapalıysa koda dahil edilmez (kasadaki fiş iskontosuyla aynı).
  if o.discount > 0 then
    v_base := 0; v_cnt := 0;
    for v_x in select * from jsonb_array_elements(v_items || v_accs) loop
      if v_stk or not (v_x ? 'kb') then
        v_cnt := v_cnt + 1;
        v_base := v_base + coalesce((v_x ->> 'qty')::int, 1) * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric;
      end if;
    end loop;
    if v_cnt = 0 or o.discount > v_base + 0.001 then raise exception 'İndirim kodu tutarı (%) indirime açık ürün toplamından (%) büyük', o.discount, v_base; end if;
    v_left := o.discount; v_i := 0; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_items) loop
      if v_stk or not (v_x ? 'kb') then
        v_i := v_i + 1;
        v_pts := case when v_i = v_cnt then v_left else round(o.discount * ((v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
        v_left := v_left - v_pts;
        v_x := v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts);
      end if;
      v_arr := v_arr || v_x;
    end loop;
    v_items := v_arr; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_accs) loop
      if v_stk or not (v_x ? 'kb') then
        v_i := v_i + 1;
        v_pts := case when v_i = v_cnt then v_left
                      else round(o.discount * ((v_x ->> 'qty')::int * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
        v_left := v_left - v_pts;
        v_x := v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts);
      end if;
      v_arr := v_arr || v_x;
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

-- p: {pay_method: havale|magaza, delivery: kargo|magaza, customer: {name, phone, email}, shipping: {...},
--     shipping_fee, coupon_code, total (müşteriye gösterilen), consents, note, ip_hash,
--     lines: [{ref, parent_ref, kind, product_id, accessory_id, package_id, warranty_package_id, title, qty, unit_price, meta}]}
create or replace function public.web_order_create(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare
  v_pay text := p ->> 'pay_method';
  v_del text := coalesce(nullif(p ->> 'delivery', ''), 'kargo');
  v_cust jsonb := coalesce(p -> 'customer', '{}');
  v_ship numeric := round(coalesce((p ->> 'shipping_fee')::numeric, 0), 2);
  v_code text := nullif(trim(coalesce(p ->> 'coupon_code', '')), '');
  v_ip text := nullif(p ->> 'ip_hash', '');
  v_min int; v_contact uuid; v_id uuid; v_no text; v_lid uuid; v_par uuid;
  v_refs jsonb := '{}'; l jsonb; v_n int := 0; v_top int := 0;
  v_sub numeric := 0; v_pkg numeric := 0; v_disc numeric := 0; v_total numeric; v_cc jsonb; v_hold jsonb;
begin
  if v_pay is null or v_pay not in ('havale', 'magaza') then raise exception 'Ödeme şekli geçersiz'; end if;
  if v_del not in ('kargo', 'magaza') then raise exception 'Teslimat şekli geçersiz'; end if;
  if v_pay = 'magaza' and v_del <> 'magaza' then raise exception 'Mağazada ödeme yalnız mağazadan teslimde seçilebilir'; end if;
  if v_del = 'magaza' then v_ship := 0; end if;
  if v_ship < 0 then raise exception 'Kargo ücreti geçersiz'; end if;
  if jsonb_typeof(p -> 'lines') <> 'array' or jsonb_array_length(p -> 'lines') = 0 then raise exception 'Sepet boş'; end if;
  if jsonb_array_length(p -> 'lines') > 120 then raise exception 'Sepette çok fazla satır var'; end if;

  -- Aynı yerden ya da aynı numarayla çok sayıda ödenmemiş sipariş (stok kilitleme kötüye kullanımı)
  if v_ip is not null and (select count(*) from web_orders where ip_hash = v_ip and status = 'odeme_bekliyor' and created_at > now() - interval '1 hour') >= 3 then
    raise exception 'Ödemesi bekleyen siparişlerin var. Önce onları tamamla ya da biraz sonra tekrar dene.'; end if;

  v_min := case v_pay
    when 'havale' then coalesce(nullif(_site_setting('havale_bekleme_dk') #>> '{}', '')::int, 60)
    else 60 * coalesce(nullif(_site_setting('magaza_bekleme_saat') #>> '{}', '')::int, 24) end;

  v_contact := web_contact_for(v_cust ->> 'phone', v_cust ->> 'name', nullif(v_cust ->> 'email', ''));
  if (select count(*) from web_orders w where w.contact_id = v_contact and w.status = 'odeme_bekliyor' and w.created_at > now() - interval '1 hour') >= 3 then
    raise exception 'Ödemesi bekleyen siparişlerin var. Önce onları tamamla ya da biraz sonra tekrar dene.'; end if;

  -- Tutar önce hesaplanır (bildirim siparişin eklendiği anda doğru tutarla düşsün)
  for l in select * from jsonb_array_elements(p -> 'lines') loop
    if nullif(l ->> 'parent_ref', '') is null then
      v_top := v_top + 1;
      v_sub := v_sub + coalesce((l ->> 'qty')::int, 1) * round((l ->> 'unit_price')::numeric, 2);
      if l ->> 'kind' = 'paket' then v_pkg := v_pkg + coalesce((l ->> 'qty')::int, 1) * round((l ->> 'unit_price')::numeric, 2); end if;
    end if;
  end loop;
  if v_top = 0 then raise exception 'Sepet boş'; end if;
  if v_code is not null then
    v_cc := web_coupon_quote(v_code, v_sub, v_pkg);
    if not (v_cc ->> 'ok')::boolean then raise exception '%', v_cc ->> 'err'; end if;
    v_disc := (v_cc ->> 'discount')::numeric;
  end if;
  v_total := v_sub - v_disc + v_ship;
  if p ? 'total' and abs(v_total - (p ->> 'total')::numeric) > 0.01 then
    raise exception 'Sepet tutarı değişti (% ₺). Sayfayı yenileyip tekrar dene.', replace(to_char(v_total, 'FM9999999990.00'), '.', ','); end if;

  insert into web_orders (pay_method, delivery, contact_id, customer, shipping, shipping_fee, consents, note, ip_hash,
                          subtotal, discount, total, coupon_id, coupon_code)
  values (v_pay, v_del, v_contact,
          jsonb_build_object('name', left(trim(v_cust ->> 'name'), 120), 'phone', left(trim(v_cust ->> 'phone'), 20), 'email', left(trim(coalesce(v_cust ->> 'email', '')), 160)),
          case when v_del = 'kargo' then coalesce(p -> 'shipping', '{}') else '{}'::jsonb end,
          v_ship, coalesce(p -> 'consents', '{}'), nullif(left(trim(coalesce(p ->> 'note', '')), 500), ''), v_ip,
          v_sub, v_disc, v_total, (v_cc ->> 'id')::uuid, v_cc ->> 'code')
  returning id, order_no into v_id, v_no;

  for l in select * from jsonb_array_elements(p -> 'lines') loop
    v_n := v_n + 1;
    v_par := null;
    if nullif(l ->> 'parent_ref', '') is not null then
      v_par := (v_refs ->> (l ->> 'parent_ref'))::uuid;
      if v_par is null then raise exception 'Paket satırı bulunamadı'; end if;
    end if;
    insert into web_order_lines (order_id, line_no, kind, parent_id, product_id, accessory_id, package_id, warranty_package_id, title, qty, unit_price, meta)
    values (v_id, v_n, l ->> 'kind', v_par, nullif(l ->> 'product_id', '')::uuid, nullif(l ->> 'accessory_id', '')::uuid,
            nullif(l ->> 'package_id', '')::uuid, nullif(l ->> 'warranty_package_id', '')::uuid,
            left(l ->> 'title', 160), coalesce((l ->> 'qty')::int, 1), round((l ->> 'unit_price')::numeric, 2), coalesce(l -> 'meta', '{}'))
    returning id into v_lid;
    if nullif(l ->> 'ref', '') is not null then v_refs := v_refs || jsonb_build_object(l ->> 'ref', v_lid); end if;
  end loop;

  v_hold := web_hold_create(v_id, v_min);
  insert into web_order_events (order_id, status_from, status_to, note, actor)
  values (v_id, null, 'odeme_bekliyor', case v_pay when 'havale' then 'Havale/EFT bekleniyor' else 'Mağazada ödenecek' end, 'site');
  return jsonb_build_object('id', v_id, 'order_no', v_no, 'total', v_total, 'pay_deadline', v_hold ->> 'expires_at');
end $$;

revoke all on function public.web_coupon_quote(text, numeric, numeric) from public, anon, authenticated;
grant execute on function public.web_coupon_quote(text, numeric, numeric) to service_role;
revoke all on function public._web_order_to_sale(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.web_order_create(jsonb) from public, anon, authenticated;
grant execute on function public.web_order_create(jsonb) to service_role;

insert into public.schema_migrations (num, file) values (213, '213_site_siparis_olustur.sql') on conflict (num) do nothing;
