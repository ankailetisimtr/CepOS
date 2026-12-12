-- CepOS Web Sitesi içerik ekranları (210) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(11);

insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000000d1', 'icerik@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000d2', 'kasa@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000000d1', 'İçerik Müdür', 'manager', true),
  ('00000000-0000-0000-0000-0000000000d2', 'Kasa Personel', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, role = excluded.role, active = true;
update role_permissions set allowed = true where role = 'manager' and permission = 'manage_site';
update role_permissions set allowed = false where role = 'manager' and permission = 'manage_accessories';
update role_permissions set allowed = false where role = 'staff' and permission in ('manage_site', 'manage_accessories');
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000000e9', 'Test Kartlık', 'Kartlık', 499.90, 3);

select ok(exists (select 1 from app_settings where key = 'site_icerik_v'), 'içerik bölümü işareti kuruldu');

-- manage_site yetkili müdür (aksesuar yetkisi yok)
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ insert into accessory_catalog (accessory_id, published, title) values ('00000000-0000-0000-0000-0000000000e9', true, 'MagSafe Kartlık') $$, 'site yetkilisi aksesuarı kataloğa ekler');
select lives_ok($$ insert into accessory_models (accessory_id, brand, model) values ('00000000-0000-0000-0000-0000000000e9', 'Apple', 'iPhone 15') $$, 'site yetkilisi uyumlu model ekler');
select lives_ok($$ insert into accessory_catalog_photos (accessory_id, path) values ('00000000-0000-0000-0000-0000000000e9', 'aksesuar/x/1.jpg') $$, 'site yetkilisi fotoğraf kaydı ekler');
select lives_ok($$ insert into storage.objects (bucket_id, name, owner) values ('anka-katalog', 'aksesuar/00000000-0000-0000-0000-0000000000e9/1.jpg', '00000000-0000-0000-0000-0000000000d1') $$, 'site yetkilisi aksesuar klasörüne fotoğraf yükler');
select throws_ok($$ insert into storage.objects (bucket_id, name, owner) values ('anka-katalog', '00000000-0000-0000-0000-0000000000e9/2.jpg', '00000000-0000-0000-0000-0000000000d1') $$, '42501', null, 'cihaz klasörüne yükleyemez (katalog yetkisi gerekir)');
select lives_ok($$ insert into site_content (key, value) values ('guven_bandi', '[{"big":"500 ₺+","text":"Ücretsiz kargo"}]') $$, 'site yetkilisi içerik yazar');
reset role;

-- yetkisiz personel
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d2","role":"authenticated"}';
set local role authenticated;
select throws_ok($$ insert into accessory_catalog (accessory_id, published) values ('00000000-0000-0000-0000-0000000000e9', false) on conflict (accessory_id) do update set published = false $$, '42501', null, 'yetkisiz personel kataloğu değiştiremez');
select throws_ok($$ insert into storage.objects (bucket_id, name, owner) values ('anka-katalog', 'aksesuar/x/3.jpg', '00000000-0000-0000-0000-0000000000d2') $$, '42501', null, 'yetkisiz personel fotoğraf yükleyemez');
reset role;

select is((select published from accessory_catalog where accessory_id = '00000000-0000-0000-0000-0000000000e9'), true, 'katalog kaydı değişmedi');
select ok((accessory_catalog_public('{}'::jsonb))::text like '%MagSafe Kartlık%', 'yayındaki aksesuar sitenin okumasında görünür');

select * from finish();
rollback;
