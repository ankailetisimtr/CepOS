-- CepOS Web Sitesi bölümü personel işlemleri (209) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(18);

insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2) on conflict do nothing;
insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000000b1', 'web@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'mudur@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b3', 'personel@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000000b1', 'Web Sitesi', 'staff', true),
  ('00000000-0000-0000-0000-0000000000b2', 'Test Müdür', 'manager', true),
  ('00000000-0000-0000-0000-0000000000b3', 'Test Personel', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, role = excluded.role, active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true) on conflict (role, permission) do update set allowed = true;
update role_permissions set allowed = true where role = 'manager' and permission = 'manage_site_orders';
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000000b1"') on conflict (key) do update set value = excluded.value;
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 'Kılıf', 500, 5);
insert into contacts (id, kind, name, phone) values ('00000000-0000-0000-0000-0000000000c1', 'musteri', 'Site Müşterisi', '05550000009');

select ok(exists (select 1 from role_permissions where permission = 'manage_site_orders' and role = 'staff' and not allowed), 'yeni yetki personelde kapalı başlar');
select ok(exists (select 1 from app_settings where key = 'site_v'), 'bölüm işareti kuruldu');

-- havale siparişi (bildirim düşmeli)
insert into web_orders (id, pay_method, contact_id, total, customer, delivery) values
  ('00000000-0000-0000-0000-00000000ab01', 'havale', '00000000-0000-0000-0000-0000000000c1', 1000, '{"name":"Site Müşterisi"}', 'kargo');
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values ('00000000-0000-0000-0000-00000000ab01', 1, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Kılıf', 2, 500);
select web_hold_create('00000000-0000-0000-0000-00000000ab01', 60 * 24);
select ok(exists (select 1 from notifications where ref_id = '00000000-0000-0000-0000-00000000ab01' and title like '%havale bekleniyor%'), 'havale bekleyen sipariş bildirimi düştü');

-- yetkisiz personel
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b3","role":"authenticated"}';
set local role authenticated;
select throws_like($$ select web_order_convert('00000000-0000-0000-0000-00000000ab01') $$, '%yetkiniz yok%', 'yetkisi olmayan havale onaylayamaz');
select throws_like($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'iptal') $$, '%yetkiniz yok%', 'yetkisi olmayan iptal edemez');
reset role;

-- yetkili müdür
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
set local role authenticated;
select throws_like($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'hazirlaniyor') $$, '%ödeme onaylanmalı%', 'ödenmeden hazırlanmaya alınmaz');
select is((web_order_convert('00000000-0000-0000-0000-00000000ab01') ->> 'ok')::boolean, true, 'müdür havaleyi onayladı → satışa çevrildi');
reset role;
select is((select staff_id from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-00000000ab01'), '00000000-0000-0000-0000-0000000000b1'::uuid, 'satış Web Sitesi personeli adına');
select ok(exists (select 1 from web_order_events where order_id = '00000000-0000-0000-0000-00000000ab01' and actor = 'Test Müdür'), 'onaylayan personel geçmişe yazıldı');
select ok(exists (select 1 from notifications where ref_id = '00000000-0000-0000-0000-00000000ab01' and title like 'Yeni site siparişi%'), 'yeni site siparişi bildirimi düştü');
set local role authenticated;
select lives_ok($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'hazirlaniyor') $$, 'hazırlanıyor');
select throws_like($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'kargoda') $$, '%takip numarası%', 'takip numarasız kargoya verilmez');
select lives_ok($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'kargoda', '{"carrier":"Test Kargo","tracking":"TK123"}') $$, 'kargoya verildi');
select lives_ok($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'teslim_edildi') $$, 'teslim edildi');
select throws_like($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab01', 'iptal') $$, '%İade ve Değişim%', 'ödenmiş sipariş buradan iptal edilmez');
reset role;
select is((select cargo ->> 'tracking' from web_orders where id = '00000000-0000-0000-0000-00000000ab01'), 'TK123', 'takip numarası kaydedildi');

-- ödeme bekleyen siparişin iptali stoğu bırakır
insert into web_orders (id, pay_method, contact_id, total) values ('00000000-0000-0000-0000-00000000ab02', 'havale', '00000000-0000-0000-0000-0000000000c1', 500);
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values ('00000000-0000-0000-0000-00000000ab02', 1, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Kılıf', 1, 500);
select web_hold_create('00000000-0000-0000-0000-00000000ab02', 60);
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ select web_order_set_status('00000000-0000-0000-0000-00000000ab02', 'iptal', '{"note":"müşteri vazgeçti"}') $$, 'ödeme bekleyen sipariş iptal edildi');
reset role;
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e1'), 3, 'iptalde stok geri geldi (5 - 2 satılan = 3)');

select * from finish();
rollback;
