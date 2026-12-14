-- Çok seçenekli / stoksuz varyant ve telefon modeli listesi (218) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(21);

insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000218d1', 'site218@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000218d2', 'kasa218@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000218d1', 'Site Müdür', 'manager', true),
  ('00000000-0000-0000-0000-0000000218d2', 'Kasa Personel', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, role = excluded.role, active = true;
update role_permissions set allowed = true where role = 'manager' and permission = 'manage_site';
update role_permissions set allowed = false where role = 'staff' and permission = 'manage_site';
insert into contacts (id, kind, name, phone) values ('00000000-0000-0000-0000-0000000218c1', 'musteri', 'Test Müşteri', '5550000218');

-- Seçenek adları
select lives_ok($$ insert into accessory_families (id, name, category, option_names) values ('00000000-0000-0000-0000-0000000218f1', 'Test Kaplama', 'Kaplama', '{Doku,Desen,Renk}') $$, 'üç seçenek adı kabul edilir');
select lives_ok($$ insert into accessory_families (name, category) values ('Test Kılıf Ailesi', 'Kılıf') $$, 'seçenek adı olmadan eskisi gibi');
select throws_ok($$ insert into accessory_families (name, option_names) values ('X1', '{Doku}') $$, '23514', null, 'tek seçenek adı reddedilir');
select throws_ok($$ insert into accessory_families (name, option_names) values ('X2', '{A,B,C,D}') $$, '23514', null, 'dörtten fazla reddedilir');
select throws_ok($$ insert into accessory_families (name, option_names) values ('X3', '{Doku," "}') $$, '23514', null, 'boş seçenek adı reddedilir');

-- Stoksuz ana ürün: eklenen varyant stoksuz başlar; ayar yetkiyle değişir
insert into role_permissions (role, permission, allowed) values ('manager', 'manage_accessories', true) on conflict (role, permission) do update set allowed = true;
insert into accessory_families (id, name, made_to_order) values ('00000000-0000-0000-0000-0000000218f2', 'Test Stoksuz Aile', true);
insert into accessories (id, name, family_id, variant_label, sale_price) values ('00000000-0000-0000-0000-0000000218a4', 'x', '00000000-0000-0000-0000-0000000218f2', 'Kırmızı', 10);
select is((select is_service from accessories where id = '00000000-0000-0000-0000-0000000218a4'), true, 'stoksuz ana ürüne eklenen varyant stoksuz');
insert into accessories (id, name, family_id, variant_label, sale_price) values ('00000000-0000-0000-0000-0000000218a5', 'x', '00000000-0000-0000-0000-0000000218f1', 'Normal varyant', 10);
select is((select is_service from accessories where id = '00000000-0000-0000-0000-0000000218a5'), false, 'stoksuz olmayan ana ürünün varyantı etkilenmez');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000218d1","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ select set_accessory_family_options('00000000-0000-0000-0000-0000000218f2', '{Renk,Boy}', false) $$, 'yetkili seçenek adlarını ve stok ayarını değiştirir');
reset role;
select is((select is_service from accessories where id = '00000000-0000-0000-0000-0000000218a4'), false, 'stoksuz kapatılınca varyant stoklu olur');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000218d2","role":"authenticated"}';
set local role authenticated;
select throws_ok($$ select set_accessory_family_options('00000000-0000-0000-0000-0000000218f2', null, true) $$, 'P0001', 'Ürün düzenleme yetkiniz yok', 'yetkisiz personel değiştiremez');
reset role;

-- Stoksuz varyant, stoklu ürün ve varyantsız hizmet
insert into accessories (id, name, family_id, variant_label, category, sale_price, stock_qty, is_service) values
  ('00000000-0000-0000-0000-0000000218a1', 'x', '00000000-0000-0000-0000-0000000218f1', 'Süet · Mat · Siyah', 'Kaplama', 899.90, 0, true);
insert into accessories (id, name, category, sale_price, stock_qty, is_service) values
  ('00000000-0000-0000-0000-0000000218a2', 'Test Hizmet 218', 'Hizmet', 100, 0, true),
  ('00000000-0000-0000-0000-0000000218a3', 'Test Stoklu 218', 'Kılıf', 300, 0, false);
insert into accessory_catalog (accessory_id, published, universal) values
  ('00000000-0000-0000-0000-0000000218a1', true, true), ('00000000-0000-0000-0000-0000000218a2', true, true), ('00000000-0000-0000-0000-0000000218a3', true, true);

set local role anon;
select is((select count(*)::int from jsonb_array_elements(accessory_catalog_public('{}')) x where x ->> 'id' = '00000000-0000-0000-0000-0000000218a1'), 1, 'stoksuz varyant katalogda');
select is((select x ->> 'in_stock' from jsonb_array_elements(accessory_catalog_public('{}')) x where x ->> 'id' = '00000000-0000-0000-0000-0000000218a1'), 'true', 'stoksuz varyant her zaman stokta');
select is((select x -> 'options' from jsonb_array_elements(accessory_catalog_public('{}')) x where x ->> 'id' = '00000000-0000-0000-0000-0000000218a1'), '["Doku", "Desen", "Renk"]'::jsonb, 'seçenek adları katalogda');
select is((select count(*)::int from jsonb_array_elements(accessory_catalog_public('{}')) x where x ->> 'id' = '00000000-0000-0000-0000-0000000218a2'), 0, 'varyantsız hizmet katalogda yok (eskisi gibi)');
select is((select x ->> 'in_stock' from jsonb_array_elements(accessory_catalog_public('{}')) x where x ->> 'id' = '00000000-0000-0000-0000-0000000218a3'), 'false', 'stoklu ürün stoksuzsa stokta değil (eskisi gibi)');
select throws_ok($$ select * from phone_models $$, '42501', null, 'tarayıcı telefon listesine doğrudan erişemez');
reset role;

-- Telefon modelleri: yalnız site yetkilisi düzenler, herkese açık listede yalnız açıklar
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000218d1","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ insert into phone_models (brand, model) values ('Apple', 'Test iPhone 218'), ('Apple', 'Test Kapalı 218') $$, 'site yetkilisi model ekler');
update phone_models set active = false where model = 'Test Kapalı 218';
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000218d2","role":"authenticated"}';
set local role authenticated;
select throws_ok($$ insert into phone_models (brand, model) values ('Apple', 'Yetkisiz 218') $$, '42501', null, 'yetkisiz personel model ekleyemez');
reset role;
select is((select count(*)::int from jsonb_array_elements(phone_models_public()) x where x ->> 'model' like 'Test % 218'), 1, 'herkese açık listede yalnız açık model');

-- Stoksuz varyantın site siparişi: stok ayırma onu atlar, stok değişmez
insert into web_orders (id, pay_method, contact_id) values ('00000000-0000-0000-0000-0000000218b1', 'havale', '00000000-0000-0000-0000-0000000218c1');
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price, meta) values
  ('00000000-0000-0000-0000-0000000218b1', 1, 'aksesuar', '00000000-0000-0000-0000-0000000218a1', 'Test Kaplama', 2, 899.90, '{"brand":"Apple","model":"iPhone 17 Pro"}');
select lives_ok($$ select web_hold_create('00000000-0000-0000-0000-0000000218b1', 60) $$, 'stoksuz varyantla sipariş ayrılır');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000218a1'), 0, 'stoksuz varyantın stoğu değişmez');

select * from finish();
rollback;
