-- 222 Takas Desteği Kampanyası testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(46);

insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2), ('pos', 'POS', 'banka', 3) on conflict do nothing;
insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000007a1', 'sahip222@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000007a2', 'kasa222@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000007a3', 'web222@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000007a1', 'Sahip 222', 'owner', true),
  ('00000000-0000-0000-0000-0000000007a2', 'Kasa 222', 'staff', true),
  ('00000000-0000-0000-0000-0000000007a3', 'Web Sitesi 222', 'manager', true)
  on conflict (id) do update set role = excluded.role, active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true), ('staff', 'give_discount', false),
  ('manager', 'make_sale', true), ('manager', 'give_discount', true) on conflict (role, permission) do update set allowed = excluded.allowed;
insert into staff_settings (profile_id, commission_rate) values ('00000000-0000-0000-0000-0000000007a2', 0), ('00000000-0000-0000-0000-0000000007a3', 0)
  on conflict (profile_id) do update set commission_rate = 0;
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000007a3"'), ('havale_bekleme_dk', '60'), ('magaza_bekleme_saat', '24')
  on conflict (key) do update set value = excluded.value;
update app_settings set value = (value::jsonb || '{"on": true}'::jsonb)::text where key = 'email_rules';
update campaigns set active = true, rules = '{"amount": 1000, "valid_days": null}' where kind = 'takas_destegi';
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000007e1', 'Kılıf 222', 'Kılıf', 500, 10);
insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-0000000007d1', 'Telefon', 'Sıfır', 'Tel 222 A', '356000000222011', 'stokta', 'toptan'),
  ('00000000-0000-0000-0000-0000000007d2', 'Telefon', 'Yenilenmiş', 'Tel 222 B', '356000000222029', 'stokta', 'toptan'),
  ('00000000-0000-0000-0000-0000000007d3', 'Telefon', '2. El', 'Tel 222 C', '356000000222037', 'stokta', 'toptan');
insert into trade_requests (id, req_no, name, phone, email, status, model, answers, history) values
  ('00000000-0000-0000-0000-0000000007c1', 'D-T222A', 'Ayşe Yılmaz', '05550000222', 'ayse222@test.local', 'iletisim', 'iPhone 12', '{}', '[]'),
  ('00000000-0000-0000-0000-0000000007c2', 'D-T222B', 'Mehmet Kaya', '05550000223', null, 'iletisim', 'iPhone 11', '{}', '[]');

create temp table k (n text primary key, v text);
grant all on k to public;

-- ---------- A) Otomatik kupon: talep "Cihaz alındı" olunca ----------
update trade_requests set status = 'alindi' where id = '00000000-0000-0000-0000-0000000007c1';
select is((select count(*)::int from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c1'), 1, 'A: cihaz alınınca kupon üretildi');
select is((select amount from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c1'), 1000::numeric, 'A: tutar kampanyadan (1.000 ₺)');
select matches((select code from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c1'), '^TAKAS-[A-Z2-9]{6}$', 'A: kod biçimi TAKAS-XXXXXX');
select is((select count(*)::int from email_queue where kind = 'takas_kupon' and to_email = 'ayse222@test.local'), 1, 'A: kupon e-postası kuyruğa alındı');
select is((select data ->> 'ad' from email_queue where kind = 'takas_kupon' and to_email = 'ayse222@test.local'), 'Ayşe', 'A: e-postada müşterinin adı');
insert into k select 'a', code from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c1';
update trade_requests set status = 'iletisim' where id = '00000000-0000-0000-0000-0000000007c1';
update trade_requests set status = 'alindi' where id = '00000000-0000-0000-0000-0000000007c1';
select is((select count(*)::int from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c1'), 1, 'A: talep yeniden "alındı" olunca ikinci kupon yok');
update trade_requests set status = 'alindi' where id = '00000000-0000-0000-0000-0000000007c2';
select is((select count(*)::int from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c2'), 1, 'A: e-postası olmayan müşteriye de kupon');
select is((select count(*)::int from email_queue where kind = 'takas_kupon' and ref_id = (select id from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c2')), 0, 'A: e-posta yoksa kuyruk yok');
insert into k select 'b', code from trade_coupons where trade_request_id = '00000000-0000-0000-0000-0000000007c2';

-- ---------- B) Kampanya ayarı: yalnız sahip; tutar siteye yansır; eski kupon tutarı değişmez ----------
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000007a2","role":"authenticated"}';
set local role authenticated;
select throws_like($$ select takas_kampanya_kaydet('{"amount": 1500}') $$, '%yalnız işletme sahibi%', 'B: personel tutarı değiştiremez');
select throws_like($$ select takas_kupon_olustur('{"name": "X"}') $$, '%yalnız işletme sahibi%', 'B: personel elle kupon üretemez');
select throws_ok($$ select count(*) from trade_coupons $$, '42501', null, 'B: personel kupon tablosunu doğrudan okuyamaz');
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000007a1","role":"authenticated"}';
set local role authenticated;
select is((takas_kampanya_kaydet('{"amount": 1500, "valid_days": 90, "on": true}') ->> 'amount')::numeric, 1500::numeric, 'B: sahip tutarı 1.500 yaptı');
select is((takas_destegi_public() ->> 'amount')::numeric, 1500::numeric, 'B: sitedeki tutar değişti');
select is((takas_kupon_olustur('{"name": "Elle Müşteri", "email": "elle222@test.local"}') ->> 'amount')::numeric, 1500::numeric, 'B: yeni kupon yeni tutarla');
select is((takas_kupon_liste() -> 'counts' ->> 'aktif')::int >= 3, true, 'B: liste kuponları sayıyor');
select throws_like($$ select takas_kampanya_kaydet('{"amount": 0}') $$, '%1 ile 100.000%', 'B: sıfır tutar kabul edilmez');
reset role;
select is((select amount from trade_coupons where code = (select v from k where n = 'a')), 1000::numeric, 'B: verilmiş kuponun tutarı değişmedi');
select ok((select expires_on from trade_coupons where name = 'Elle Müşteri') = local_date(now()) + 90, 'B: geçerlilik 90 gün');
select is((select email from trade_coupons where name = 'Elle Müşteri'), 'elle222@test.local', 'B: elle kuponun e-postası');

-- ---------- C) Mağazada kullanım (indirim yetkisi olmayan kasiyer) ----------
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000007a2","role":"authenticated"}';
set local role authenticated;
select is((takas_kupon_bak(lower(replace((select v from k where n = 'a'), '-', ' '))) ->> 'ok')::boolean, true, 'C: kod yazım farkıyla da bulunur');
select is((takas_kupon_bak('TAKAS-YOK999') ->> 'ok')::boolean, false, 'C: olmayan kod');
select throws_like(format($$ select takas_sale(jsonb_build_object('code', %L, 'product_id', '00000000-0000-0000-0000-0000000007d1', 'via', 'complete',
  'payload', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000007d1', 'price', 30000, 'discount', 1000))) ||
             jsonb_build_object('accessories', jsonb_build_array(jsonb_build_object('accessory_id', '00000000-0000-0000-0000-0000000007e1', 'qty', 1, 'price', 500, 'discount', 100))) ||
             jsonb_build_object('payments', jsonb_build_array(jsonb_build_object('method', 'nakit', 'amount', 29400))))) $$, (select v from k where n = 'a')),
  '%İndirim verme yetkiniz yok%', 'C: kuponla birlikte yetkisiz başka indirim girilemez');
select throws_like(format($$ select takas_sale(jsonb_build_object('code', %L, 'product_id', '00000000-0000-0000-0000-0000000007d1', 'via', 'complete',
  'payload', jsonb_build_object('accessories', jsonb_build_array(jsonb_build_object('accessory_id', '00000000-0000-0000-0000-0000000007e1', 'qty', 1, 'price', 500, 'discount', 500)),
             'payments', '[]'::jsonb))) $$, (select v from k where n = 'a')),
  '%yalnız telefon satışında%', 'C: telefonsuz fişte kupon geçmez');
insert into k select 'sale', takas_sale(jsonb_build_object('code', (select v from k where n = 'a'), 'product_id', '00000000-0000-0000-0000-0000000007d1', 'via', 'complete',
  'payload', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000007d1', 'price', 30000, 'discount', 1000)),
             'accessories', jsonb_build_array(jsonb_build_object('accessory_id', '00000000-0000-0000-0000-0000000007e1', 'qty', 1, 'price', 500, 'discount', 0)),
             'payments', jsonb_build_array(jsonb_build_object('method', 'nakit', 'amount', 29500))))) ->> 'id';
reset role;
select is((select status from trade_coupons where code = (select v from k where n = 'a')), 'kullanildi', 'C: kupon kullanıldı');
select is((select sale_id::text from trade_coupons where code = (select v from k where n = 'a')), (select v from k where n = 'sale'), 'C: kupon satışa bağlandı');
select is((select discount from sale_items where sale_id = (select v from k where n = 'sale')::uuid), 1000::numeric, 'C: indirim telefon satırında');
select is((select total from sales where id = (select v from k where n = 'sale')::uuid), 29500::numeric, 'C: satış tutarı 30.500 − 1.000');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000007a2","role":"authenticated"}';
set local role authenticated;
select is(takas_kupon_bak((select v from k where n = 'a')) ->> 'err', 'Bu Takas Desteği kuponu kullanılmış.', 'C: ikinci kullanım yok');
select throws_like(format($$ select takas_sale(jsonb_build_object('code', %L, 'product_id', '00000000-0000-0000-0000-0000000007d2', 'via', 'complete',
  'payload', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000007d2', 'price', 20000, 'discount', 1000)),
             'payments', jsonb_build_array(jsonb_build_object('method', 'nakit', 'amount', 19000))))) $$, (select v from k where n = 'a')),
  '%kullanılmış%', 'C: kullanılmış kupon satışta reddedilir');
reset role;

-- ---------- D) Satış iptali kuponu geri açar ----------
update sales set status = 'iptal' where id = (select v from k where n = 'sale')::uuid;
select is((select status from trade_coupons where code = (select v from k where n = 'a')), 'aktif', 'D: satış iptal olunca kupon yeniden kullanılabilir');
select is((select sale_id from trade_coupons where code = (select v from k where n = 'a')), null, 'D: satış bağı kalktı');

-- ---------- E) Site: kupon yalnız telefona, tek kod; iptalde geri açılır ----------
select is((web_kod_quote((select v from k where n = 'b'), 500, 0, 0) ->> 'ok')::boolean, false, 'E: sepette telefon yoksa geçmez');
select is((web_kod_quote((select v from k where n = 'b'), 20500, 0, 20000) ->> 'discount')::numeric, 1000::numeric, 'E: telefonlu sepette 1.000 ₺');
select is((web_kod_quote((select v from k where n = 'b'), 900, 0, 600) ->> 'discount')::numeric, 600::numeric, 'E: indirim telefon tutarını aşmaz');
select is((web_order_create(jsonb_build_object('pay_method', 'havale', 'delivery', 'kargo', 'coupon_code', (select v from k where n = 'b'), 'total', 19500, 'ip_hash', 'ip222',
  'customer', '{"name":"Mehmet Kaya","phone":"05550000223","email":"m222@test.local"}'::jsonb, 'shipping', '{"city":"İstanbul"}'::jsonb,
  'lines', '[{"kind":"cihaz","product_id":"00000000-0000-0000-0000-0000000007d3","title":"Tel 222 C","qty":1,"unit_price":20000},
             {"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000007e1","title":"Kılıf 222","qty":1,"unit_price":500}]'::jsonb)) ->> 'total')::numeric,
  19500::numeric, 'E: siparişte 20.500 − 1.000');
select is((select status from trade_coupons where code = (select v from k where n = 'b')), 'ayrildi', 'E: kupon siparişe ayrıldı');
select is((select trade_coupon_id from web_orders where ip_hash = 'ip222'), (select id from trade_coupons where code = (select v from k where n = 'b')), 'E: sipariş kupona bağlandı');
select is((web_order_paid((select id from web_orders where ip_hash = 'ip222'), jsonb_build_object('method', 'havale', 'amount', 19500)) ->> 'ok')::boolean, true, 'E: ödeme onaylandı, satış oluştu');
select is((select si.discount from sale_items si join web_orders w on w.sale_id = si.sale_id where w.ip_hash = 'ip222'), 1000::numeric, 'E: indirimin tamamı telefonda');
select is((select coalesce(sum(l.discount), 0) from sale_accessory_items l join web_orders w on w.sale_id = l.sale_id where w.ip_hash = 'ip222'), 0::numeric, 'E: aksesuara indirim yok');
select is((select status from trade_coupons where code = (select v from k where n = 'b')), 'kullanildi', 'E: kupon kullanıldı');
-- ayrılmış kupon, sipariş iptal olunca geri açılır
update trade_coupons set status = 'ayrildi', sale_id = null where code = (select v from k where n = 'b');
update web_orders set status = 'iptal' where ip_hash = 'ip222';
select is((select status from trade_coupons where code = (select v from k where n = 'b')), 'aktif', 'E: iptal edilen siparişteki kupon geri açıldı');

-- ---------- F) E-posta Bildirimleri: önizleme ve deneme örneği (223) ----------
select is(em_sample('00000000-0000-0000-0000-0000000007a1', 'takas_kupon') -> 'data' ->> 'code', 'TAKAS-7K4P2M', 'F: önizleme örneği kupon kodu içerir');
select is((em_sample('00000000-0000-0000-0000-0000000007a1', 'takas_kupon') -> 'data' ->> 'amount')::numeric, (_tk_rules() ->> 'amount')::numeric, 'F: örnek tutar kampanyadan');

select ok((_em_defaults() -> 'kinds') ? 'takas_kupon', 'F: tür listesinde takas_kupon var');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000007a1","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ select set_email_rules(_em_rules()) $$, 'F: E-posta Bildirimleri ayarları takas türüyle kaydedilir');
reset role;

select * from finish();
rollback;
