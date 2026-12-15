-- Site eklemeleri (201–205) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(34);

-- ---------- Hazırlık (test verisi; işlem sonunda geri alınır) ----------
insert into auth.users (id, email, aud, role) values ('00000000-0000-0000-0000-00000000aa01', 'sahip@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values ('00000000-0000-0000-0000-00000000aa01', 'Test Sahip', 'owner', true)
  on conflict (id) do update set role = 'owner', active = true;
insert into contacts (id, kind, name, phone) values ('00000000-0000-0000-0000-00000000cc01', 'musteri', 'Test Müşteri', '5550000001');
insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-00000000dd01', 'Telefon', 'Yenilenmiş', 'Test Telefon 128 GB', '356000000000001', 'stokta', 'toptan'),
  ('00000000-0000-0000-0000-00000000dd02', 'Telefon', 'Sıfır', 'Test Telefon 2', '356000000000002', 'stokta', 'toptan');
insert into accessories (id, name, category, sale_price, stock_qty) values
  ('00000000-0000-0000-0000-00000000ee01', 'Test Kılıf', 'Kılıf', 500, 5),
  ('00000000-0000-0000-0000-00000000ee02', 'Test Ekran Koruma', 'Ekran Koruma', 400, 2);

-- Boş test veritabanında mağazanın kasa hesabı yok; satış testi için ekle
insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1) on conflict do nothing;

-- ---------- 201: kanal, paytr, siparişler ----------
select has_column('sales', 'channel', 'sales.channel var');
select col_default_is('sales', 'channel', 'magaza'::text, 'kanal varsayılanı magaza');
insert into sales (id, staff_id, sale_no) values ('00000000-0000-0000-0000-0000000055a1', '00000000-0000-0000-0000-00000000aa01', 'S-TEST01');
select lives_ok($$ insert into sale_payments (sale_id, method, amount) values ('00000000-0000-0000-0000-0000000055a1', 'paytr', 10) $$, 'paytr ödeme türü kabul edilir');
select lives_ok($$ insert into sale_payments (sale_id, method, amount) values ('00000000-0000-0000-0000-0000000055a1', 'pos', 10) $$, 'eski ödeme türü (pos) hâlâ kabul edilir');
select throws_ok($$ insert into sale_payments (sale_id, method, amount) values ('00000000-0000-0000-0000-0000000055a1', 'bitcoin', 10) $$, '23514', null, 'tanımsız ödeme türü reddedilir');
select throws_ok($$ insert into sales (staff_id, channel) values ('00000000-0000-0000-0000-00000000aa01', 'instagram') $$, '23514', null, 'tanımsız kanal reddedilir');

insert into web_orders (id, pay_method, contact_id) values ('00000000-0000-0000-0000-0000000077a1', 'havale', '00000000-0000-0000-0000-00000000cc01');
insert into web_order_lines (order_id, line_no, kind, product_id, title, unit_price) values ('00000000-0000-0000-0000-0000000077a1', 1, 'cihaz', '00000000-0000-0000-0000-00000000dd01', 'Test Telefon', 10000);
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values ('00000000-0000-0000-0000-0000000077a1', 2, 'aksesuar', '00000000-0000-0000-0000-00000000ee01', 'Test Kılıf', 2, 500);
select matches((select order_no from web_orders where id = '00000000-0000-0000-0000-0000000077a1'), '^W-\d{6}$', 'sipariş numarası W-000001 biçiminde');
select throws_ok($$ insert into web_order_lines (order_id, line_no, kind, title, unit_price) values ('00000000-0000-0000-0000-0000000077a1', 3, 'cihaz', 'x', 1) $$, '23514', null, 'cihaz satırı ürünsüz olamaz');

-- ---------- 202: stok ayırma ----------
select lives_ok($$ select web_hold_create('00000000-0000-0000-0000-0000000077a1', 60) $$, 'ayırma oluşur');
select is((select status from products where id = '00000000-0000-0000-0000-00000000dd01'), 'rezerve', 'cihaz rezerve oldu');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-00000000ee01'), 3, 'aksesuar stoğu 5 → 3');
select isnt((select pay_deadline from web_orders where id = '00000000-0000-0000-0000-0000000077a1'), null, 'ödeme son zamanı yazıldı');
select throws_like($$ select web_hold_create('00000000-0000-0000-0000-0000000077a1', 60) $$, '%zaten aktif ayırma%', 'aynı sipariş iki kez ayrılamaz');

-- İkinci sipariş aynı cihazı isteyemez
insert into web_orders (id, pay_method) values ('00000000-0000-0000-0000-0000000077a2', 'kart');
insert into web_order_lines (order_id, line_no, kind, product_id, title, unit_price) values ('00000000-0000-0000-0000-0000000077a2', 1, 'cihaz', '00000000-0000-0000-0000-00000000dd01', 'Test Telefon', 10000);
select throws_like($$ select web_hold_create('00000000-0000-0000-0000-0000000077a2', 15) $$, '%artık satışta değil%', 'rezerve cihaz ikinci siparişe ayrılamaz');

-- Stok yetmezse hiçbir şey ayrılmaz (cihaz da rezerve olmaz)
insert into web_orders (id, pay_method) values ('00000000-0000-0000-0000-0000000077a3', 'kart');
insert into web_order_lines (order_id, line_no, kind, product_id, title, unit_price) values ('00000000-0000-0000-0000-0000000077a3', 1, 'cihaz', '00000000-0000-0000-0000-00000000dd02', 'Test Telefon 2', 20000);
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values ('00000000-0000-0000-0000-0000000077a3', 2, 'aksesuar', '00000000-0000-0000-0000-00000000ee02', 'Ekran', 3, 400);
select throws_like($$ select web_hold_create('00000000-0000-0000-0000-0000000077a3', 15) $$, '%yeterli stok yok%', 'stok yetmezse hata');
select is((select status from products where id = '00000000-0000-0000-0000-00000000dd02'), 'stokta', 'hata olunca cihaz stokta kaldı');

-- Bırakma
select is(web_hold_release('00000000-0000-0000-0000-0000000077a1', 'test'), 2, 'iki ayırma bırakıldı');
select is((select status from products where id = '00000000-0000-0000-0000-00000000dd01'), 'stokta', 'cihaz yeniden stokta');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-00000000ee01'), 5, 'aksesuar stoğu geri 5');

-- Süre dolumu
select web_hold_create('00000000-0000-0000-0000-0000000077a1', 30);
update stock_holds set expires_at = now() - interval '1 minute' where order_id = '00000000-0000-0000-0000-0000000077a1' and status = 'aktif';
select is(web_hold_expire(), 1, 'süresi dolan bir sipariş işlendi');
select is((select status from web_orders where id = '00000000-0000-0000-0000-0000000077a1'), 'iptal', 'süre dolunca sipariş iptal');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-00000000ee01'), 5, 'süre dolunca stok geri geldi');

-- ---------- 203/204/205: herkese açık okumalar ----------
-- yerel veritabanında önceden yayında ürün kalmışsa sayımı bozmasın (test sonunda geri alınır)
update accessory_catalog set published = false where accessory_id <> '00000000-0000-0000-0000-00000000ee01';
insert into accessory_catalog (accessory_id, published) values ('00000000-0000-0000-0000-00000000ee01', true);
insert into accessory_models (accessory_id, brand, model) values ('00000000-0000-0000-0000-00000000ee01', 'Apple', 'iPhone 15');
select is(jsonb_array_length(accessory_catalog_public('{"brand":"Apple","model":"iPhone 15"}')), 1, 'uyumlu aksesuar listelenir');
select is(jsonb_array_length(accessory_catalog_public('{"brand":"Apple","model":"iPhone 12"}')), 0, 'uyumsuz modelde listelenmez');
select ok(site_content_public() ? 'categories', 'site içerikleri okunur');

-- ---------- E10: CepOS'ta ZATEN VAR (w_product_trg → _w_end). Site eklemeleri bunu bozmamalı ----------
insert into accessories (id, name, category, sale_price, is_service) values ('00000000-0000-0000-0000-00000000ee09', 'Garanti Test Paketi', 'Garanti Paketi', 5000, true);
insert into warranty_types (code, name) values ('testekran', 'Test Ekran') on conflict do nothing;
insert into warranty_packages (id, code, service_id, parts) values ('00000000-0000-0000-0000-00000000ff01', 'test_ekran', '00000000-0000-0000-0000-00000000ee09', '["testekran"]');
insert into warranties (id, package_id, contact_id, imei, device, parts) values
  ('00000000-0000-0000-0000-00000000ab01', '00000000-0000-0000-0000-00000000ff01', '00000000-0000-0000-0000-00000000cc01', '356999999999991', 'Test Cihaz', '{testekran}'),
  ('00000000-0000-0000-0000-00000000ab02', '00000000-0000-0000-0000-00000000ff01', '00000000-0000-0000-0000-00000000cc01', '356999999999992', 'Test Cihaz 2', '{testekran}');
insert into products (cat, sub, model, imei, buy_source) values ('Telefon', '2. El', 'Alınan Cihaz', '356999999999991', 'musteri');
select is((select status from warranties where id = '00000000-0000-0000-0000-00000000ab01'), 'iptal', 'müşteriden alınan IMEI''nin garantisi kapanır (mevcut kural)');
select is((select status from warranties where id = '00000000-0000-0000-0000-00000000ab02'), 'aktif', 'başka IMEI''nin garantisi etkilenmez');
insert into products (cat, sub, model, imei, buy_source) values ('Telefon', '2. El', 'Takas Cihaz', '356999999999992', 'takas');
select is((select status from warranties where id = '00000000-0000-0000-0000-00000000ab02'), 'iptal', 'takasla alınan IMEI''nin garantisi kapanır (mevcut kural)');

-- ---------- Güvenlik: tarayıcı (anon) ----------
set local role anon;
select throws_ok($$ select count(*) from web_orders $$, '42501', null, 'anon siparişleri okuyamaz');
select throws_ok($$ select web_hold_create('00000000-0000-0000-0000-0000000077a2', 15) $$, '42501', null, 'anon stok ayıramaz');
select lives_ok($$ select accessory_catalog_public() $$, 'anon aksesuar kataloğunu okuyabilir');
reset role;

-- ---------- Geriye uyumluluk: mağaza satışı aynen çalışır ----------
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-00000000aa01","role":"authenticated"}';
select lives_ok($$ select complete_sale('00000000-0000-0000-0000-00000000cc01', '[]'::jsonb, '[]'::jsonb,
  '[{"method":"nakit","amount":500}]'::jsonb, 'test', null, now(),
  '[{"accessory_id":"00000000-0000-0000-0000-00000000ee01","qty":1,"price":500,"discount":0}]'::jsonb) $$, 'mağaza satışı (complete_sale) çalışıyor');
select is((select channel from sales where note = 'test' order by created_at desc limit 1), 'magaza', 'mağaza satışı kanal=magaza olarak yazıldı');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-00000000ee01'), 4, 'mağaza satışı stoğu düşürdü (5 → 4)');

select * from finish();
rollback;
