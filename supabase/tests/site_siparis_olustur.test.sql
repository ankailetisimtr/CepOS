-- Site siparişini tek seferde oluşturma (213) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(29);

insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2), ('pos', 'POS', 'banka', 3) on conflict do nothing;
insert into auth.users (id, email, aud, role) values ('00000000-0000-0000-0000-0000000000b1', 'web@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values ('00000000-0000-0000-0000-0000000000b1', 'Web Sitesi', 'staff', true) on conflict (id) do update set active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true), ('staff', 'give_discount', true) on conflict (role, permission) do update set allowed = true;
insert into staff_settings (profile_id, commission_rate) values ('00000000-0000-0000-0000-0000000000b1', 0) on conflict (profile_id) do update set commission_rate = 0;
insert into campaigns (kind, name, active) values ('koruma', 'Koruma', true) on conflict (kind) do update set active = true;
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000000b1"'), ('havale_bekleme_dk', '60'), ('magaza_bekleme_saat', '24')
  on conflict (key) do update set value = excluded.value;
insert into accessories (id, name, category, sale_price, stock_qty) values
  ('00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 'Kılıf', 500, 5),
  ('00000000-0000-0000-0000-0000000000e2', 'Test Ekran Koruma', 'Ekran Koruma', 400, 5);
insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-0000000000d1', 'Telefon', 'Yenilenmiş', 'Test Telefon', '356000000000011', 'stokta', 'toptan'),
  ('00000000-0000-0000-0000-0000000000d2', 'Telefon', '2. El', 'Satılmış Telefon', '356000000000029', 'satildi', 'toptan');
insert into protection_packages (id, code, name, disc_type, disc_value, channel, active) values
  ('00000000-0000-0000-0000-0000000000f1', 'site_standart', 'Standart (Site)', 'fiyat', 700, 'site', true);
insert into protection_slots (id, package_id, name, qty, required) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', 'Kılıf', 1, true),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', 'Ekran koruma', 1, true);
insert into protection_slot_items (slot_id, ref_type, ref) values
  ('00000000-0000-0000-0000-0000000000a1', 'aksesuar', '00000000-0000-0000-0000-0000000000e1'),
  ('00000000-0000-0000-0000-0000000000a2', 'aksesuar', '00000000-0000-0000-0000-0000000000e2');
insert into web_coupons (code, kind, value) values ('ON10', 'yuzde', 10);

-- yardımcı: sipariş gövdesi
create temp table g (k text primary key, v jsonb);
insert into g values ('musteri', '{"name":"Site Müşterisi","phone":"05550000031","email":"m@test.local"}'),
  ('adres', '{"name":"Site Müşterisi","phone":"05550000031","city":"İstanbul","district":"Kadıköy","address":"Test Mah. 1"}');
grant select on g to public;

-- ---------- A) Havale: cihaz + paket (bileşenleriyle) ----------
select lives_ok($$ select web_order_create(jsonb_build_object(
  'pay_method', 'havale', 'delivery', 'kargo', 'customer', (select v from g where k = 'musteri'), 'shipping', (select v from g where k = 'adres'),
  'shipping_fee', 0, 'total', 20700, 'ip_hash', 'ipA', 'consents', '{"on_bilgi":"2026-12-13T10:00:00Z","mesafeli":"2026-12-13T10:00:00Z"}',
  'lines', '[{"ref":"1","kind":"cihaz","product_id":"00000000-0000-0000-0000-0000000000d1","title":"Test Telefon","qty":1,"unit_price":20000},
             {"ref":"2","kind":"paket","package_id":"00000000-0000-0000-0000-0000000000f1","title":"Standart paket","qty":1,"unit_price":700},
             {"parent_ref":"2","kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"Test Kılıf","qty":1,"unit_price":500,"meta":{"slot":"00000000-0000-0000-0000-0000000000a1"}},
             {"parent_ref":"2","kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e2","title":"Test Ekran","qty":1,"unit_price":400,"meta":{"slot":"00000000-0000-0000-0000-0000000000a2"}}]'::jsonb)) $$,
  'A: havale siparişi oluştu');
create temp table a as select * from web_orders where ip_hash = 'ipA';
grant select on a to public;
select is((select count(*)::int from a), 1, 'A: tek sipariş');
select is((select subtotal from a), 20700::numeric, 'A: ara toplam yalnız üst satırlardan (paket bileşenleri sayılmaz)');
select is((select count(*)::int from web_order_lines where order_id = (select id from a)), 4, 'A: 4 satır yazıldı');
select is((select count(*)::int from web_order_lines where order_id = (select id from a) and parent_id is not null), 2, 'A: bileşenler paket satırına bağlandı');
select is((select status from products where id = '00000000-0000-0000-0000-0000000000d1'), 'rezerve', 'A: cihaz ayrıldı');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e1'), 4, 'A: paket bileşeni stoktan düştü');
select ok((select pay_deadline from a) between now() + interval '59 minutes' and now() + interval '61 minutes', 'A: havale için 60 dakika süre');
select ok(exists (select 1 from notifications where ref_id = (select id from a) and body like '%20700.00%'), 'A: bildirim doğru tutarla düştü');
select is((web_order_paid((select id from a), jsonb_build_object('method', 'havale', 'amount', 20700)) ->> 'ok')::boolean, true, 'A: köprü siparişi satışa çevirdi');

-- ---------- B) Mağazada ödeme + indirim kodu ----------
select is((web_order_create(jsonb_build_object(
  'pay_method', 'magaza', 'delivery', 'magaza', 'customer', (select v from g where k = 'musteri'), 'coupon_code', 'on10', 'total', 900, 'ip_hash', 'ipB',
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"Test Kılıf","qty":2,"unit_price":500}]'::jsonb)) ->> 'total')::numeric,
  900::numeric, 'B: kodla 1000 → 900');
select is((select coupon_code from web_orders where ip_hash = 'ipB'), 'ON10', 'B: kod siparişe yazıldı');
select ok((select pay_deadline from web_orders where ip_hash = 'ipB') > now() + interval '23 hours', 'B: mağazada ödeme için 24 saat');

-- ---------- C) Hatalar: hiçbir şey yazılmaz ----------
select throws_like($$ select web_order_create(jsonb_build_object('pay_method', 'magaza', 'delivery', 'kargo', 'customer', (select v from g where k = 'musteri'),
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"K","qty":1,"unit_price":500}]'::jsonb)) $$, '%yalnız mağazadan teslimde%', 'C: mağazada ödeme kargoyla seçilemez');
select throws_like($$ select web_order_create(jsonb_build_object('pay_method', 'havale', 'customer', (select v from g where k = 'musteri'), 'total', 400,
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"K","qty":1,"unit_price":500}]'::jsonb)) $$, '%tutarı değişti%', 'C: gösterilen tutar tutmazsa sipariş açılmaz');
select throws_like($$ select web_order_create(jsonb_build_object('pay_method', 'havale', 'customer', (select v from g where k = 'musteri'), 'coupon_code', 'YOKKOD',
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"K","qty":1,"unit_price":500}]'::jsonb)) $$, '%geçerli değil%', 'C: geçersiz kod');
select throws_like($$ select web_order_create(jsonb_build_object('pay_method', 'havale', 'customer', (select v from g where k = 'musteri'), 'ip_hash', 'ipC',
  'lines', '[{"kind":"cihaz","product_id":"00000000-0000-0000-0000-0000000000d2","title":"Satılmış","qty":1,"unit_price":100}]'::jsonb)) $$, '%satışta değil%', 'C: satılmış cihaz sipariş edilemez');
select is((select count(*)::int from web_orders where ip_hash = 'ipC'), 0, 'C: hatalı siparişten kayıt kalmadı');

-- ---------- D) Aynı yerden çok sayıda ödenmemiş sipariş ----------
insert into web_orders (pay_method, total, ip_hash) values ('havale', 1, 'ipD'), ('havale', 1, 'ipD'), ('havale', 1, 'ipD');
select throws_like($$ select web_order_create(jsonb_build_object('pay_method', 'havale', 'customer', '{"name":"Başka Kişi","phone":"05550000032"}'::jsonb, 'ip_hash', 'ipD',
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e2","title":"E","qty":1,"unit_price":400}]'::jsonb)) $$, '%Ödemesi bekleyen siparişlerin var%', 'D: aynı yerden 4. bekleyen sipariş açılmaz');
select ok(not has_function_privilege('anon', 'public.web_order_create(jsonb)', 'execute'), 'tarayıcı (anon) bu fonksiyonu çağıramaz');

-- ---------- E) İndirim kodu + koruma paketi (paket kuralı: ayrıca iskonto kapalı) ----------
select is((web_coupon_quote('ON10', 1700, 700) ->> 'discount')::numeric, 100::numeric, 'E: kod paketi hariç tutar: (1700 − 700) × %10 = 100');
select is((web_coupon_quote('ON10', 700, 700) ->> 'ok')::boolean, false, 'E: yalnız paketten oluşan sepette kod geçmez');
update products set status = 'stokta' where id = '00000000-0000-0000-0000-0000000000d1';
insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-0000000000d3', 'Telefon', 'Yenilenmiş', 'Test Telefon 3', '356000000000037', 'stokta', 'toptan');
select is((web_order_create(jsonb_build_object(
  'pay_method', 'havale', 'customer', '{"name":"Kodlu Müşteri","phone":"05550000033"}'::jsonb, 'coupon_code', 'ON10', 'total', 1600, 'ip_hash', 'ipE',
  'lines', '[{"kind":"cihaz","product_id":"00000000-0000-0000-0000-0000000000d3","title":"Test Telefon 3","qty":1,"unit_price":1000},
             {"ref":"p","kind":"paket","package_id":"00000000-0000-0000-0000-0000000000f1","title":"Standart paket","qty":1,"unit_price":700},
             {"parent_ref":"p","kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e1","title":"Test Kılıf","qty":1,"unit_price":500,"meta":{"slot":"00000000-0000-0000-0000-0000000000a1"}},
             {"parent_ref":"p","kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e2","title":"Test Ekran","qty":1,"unit_price":400,"meta":{"slot":"00000000-0000-0000-0000-0000000000a2"}}]'::jsonb)) ->> 'total')::numeric,
  1600::numeric, 'E: kod yalnız cihaza: 1700 − %10 × 1000 = 1600');
select is((web_order_paid((select id from web_orders where ip_hash = 'ipE'), '{"method":"havale","amount":1600}') ->> 'ok')::boolean, true, 'E: kodlu + paketli sipariş satışa çevrildi');
select is((select i.discount from sale_items i join web_orders w on w.sale_id = i.sale_id where w.ip_hash = 'ipE'), 100::numeric, 'E: kod indirimi cihaza yazıldı');
select is((select sum(i.discount) from sale_accessory_items i join web_orders w on w.sale_id = i.sale_id where w.ip_hash = 'ipE'), 200::numeric, 'E: paket ürünlerinde yalnız paket indirimi (200)');

-- ---------- F) Satışa çevrilemeyen siparişte "Yeniden dene" ----------
select web_order_create(jsonb_build_object('pay_method', 'havale', 'customer', '{"name":"Tekrar Müşteri","phone":"05550000034"}'::jsonb, 'ip_hash', 'ipF',
  'lines', '[{"kind":"aksesuar","accessory_id":"00000000-0000-0000-0000-0000000000e2","title":"Test Ekran","qty":1,"unit_price":400}]'::jsonb));
create temp table st as select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e2';
grant select on st to public;
update site_settings set value = '"00000000-0000-0000-0000-0000000000ff"' where key = 'web_staff_id';   -- personel tanımsız → çevrilemez
select is((web_order_paid((select id from web_orders where ip_hash = 'ipF'), '{"method":"havale","amount":400}') ->> 'ok')::boolean, false, 'F: ilk deneme başarısız (personel tanımsız)');
update site_settings set value = '"00000000-0000-0000-0000-0000000000b1"' where key = 'web_staff_id';
select is((web_order_paid((select id from web_orders where ip_hash = 'ipF'), '{"method":"havale","amount":400}') ->> 'ok')::boolean, true, 'F: sorun giderilince yeniden deneme satışa çevirdi');

select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e2'), (select stock_qty from st), 'F: aksesuar stoğu ikinci kez düşmedi');

select * from finish();
rollback;
