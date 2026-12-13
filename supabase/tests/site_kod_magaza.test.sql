-- İndirim kodları ve mağazada ödeme (212) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(27);

insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2), ('pos', 'POS', 'banka', 3) on conflict do nothing;
insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000000b1', 'web@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'mudur@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b3', 'personel@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000000b1', 'Web Sitesi', 'staff', true),
  ('00000000-0000-0000-0000-0000000000b2', 'Test Müdür', 'manager', true),
  ('00000000-0000-0000-0000-0000000000b3', 'Test Personel', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, role = excluded.role, active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true), ('staff', 'give_discount', true), ('manager', 'make_sale', true), ('manager', 'manage_site_orders', true), ('manager', 'manage_site', true)
  on conflict (role, permission) do update set allowed = true;
insert into staff_settings (profile_id, commission_rate) values ('00000000-0000-0000-0000-0000000000b1', 0) on conflict (profile_id) do update set commission_rate = 0;
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000000b1"') on conflict (key) do update set value = excluded.value;
insert into accessories (id, name, category, sale_price, stock_qty) values
  ('00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 'Kılıf', 600, 5),
  ('00000000-0000-0000-0000-0000000000e2', 'Test Lens', 'Lens Koruma', 400, 5);
insert into contacts (id, kind, name, phone) values ('00000000-0000-0000-0000-0000000000c1', 'musteri', 'Site Müşterisi', '05550000009');

-- ---------- Kurulum ----------
select ok(exists (select 1 from app_settings where key = 'site_kod_v'), 'bölüm işareti kuruldu');
select is((select value #>> '{}' from site_settings where key = 'havale_bekleme_dk'), '60', 'havale bekleme varsayılanı 60 dk');
select is((select value #>> '{}' from site_settings where key = 'magaza_bekleme_saat'), '24', 'mağazada ödeme bekleme varsayılanı 24 saat');
select is((select value #>> '{}' from site_settings where key = 'kargo_ucretsiz_esik'), '500', 'ücretsiz kargo eşiği varsayılanı 500');

-- ---------- İndirim kodu tanımı (personel) ----------
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b3","role":"authenticated"}';
set local role authenticated;
select throws_like($$ insert into web_coupons (code, kind, value) values ('YETKISIZ', 'tutar', 10) $$, '%row-level security%', 'yetkisi olmayan kod tanımlayamaz');
select is((select count(*)::int from web_coupons), 0, 'yetkisi olmayan kodları göremez');
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
set local role authenticated;
select lives_ok($$ insert into web_coupons (id, code, kind, value, min_total) values ('00000000-0000-0000-0000-00000000cc01', 'YILBASI10', 'yuzde', 10, 500) $$, 'yetkili kod tanımlar');
select throws_like($$ insert into web_coupons (code, kind, value) values ('ASIRI', 'yuzde', 150) $$, '%check%', 'yüzde 100''ü geçemez');
select throws_like($$ insert into web_coupons (code, kind, value) values ('kucuk harf', 'tutar', 10) $$, '%check%', 'kod büyük harf ve rakamdan oluşur');
reset role;
insert into web_coupons (id, code, kind, value, max_uses) values ('00000000-0000-0000-0000-00000000cc02', 'TEK100', 'tutar', 100, 1);
insert into web_coupons (code, kind, value, ends_at) values ('ESKI', 'tutar', 50, now() - interval '1 day');
insert into web_coupons (code, kind, value, active) values ('KAPALI', 'tutar', 50, false);

-- ---------- Kod doğrulama ----------
select is((web_coupon_check('yilbasi10', 1000) ->> 'discount')::numeric, 100::numeric, 'yüzde 10: 1000 → 100 indirim (küçük harf yazılsa da)');
select is((web_coupon_check('YILBASI10', 400) ->> 'ok')::boolean, false, 'en az sepet tutarının altında geçmez');
select is((web_coupon_check('TEK100', 60) ->> 'discount')::numeric, 60::numeric, 'tutar indirimi sepetten büyük olamaz');
select is((web_coupon_check('ESKI', 1000) ->> 'ok')::boolean, false, 'süresi dolan kod geçmez');
select is((web_coupon_check('KAPALI', 1000) ->> 'ok')::boolean, false, 'kapalı kod geçmez');
insert into web_coupons (code, kind, value) values ('KIS50', 'tutar', 50);
select is((web_coupon_check(' kış50 ', 1000) ->> 'code'), 'KIS50', 'Türkçe harf ve boşlukla yazılan kod bulunur');
select is((web_coupon_check('YOK', 1000) ->> 'ok')::boolean, false, 'olmayan kod geçmez');

-- ---------- Kodlu havale siparişi: indirim kalemlere dağıtılır ----------
insert into web_orders (id, pay_method, contact_id, subtotal, discount, coupon_id, coupon_code, total, customer)
values ('00000000-0000-0000-0000-00000000dd01', 'havale', '00000000-0000-0000-0000-0000000000c1', 1000, 100, '00000000-0000-0000-0000-00000000cc02', 'TEK100', 900, '{"name":"Site Müşterisi"}');
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values
  ('00000000-0000-0000-0000-00000000dd01', 1, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 1, 600),
  ('00000000-0000-0000-0000-00000000dd01', 2, 'aksesuar', '00000000-0000-0000-0000-0000000000e2', 'Test Lens', 1, 400);
select web_hold_create('00000000-0000-0000-0000-00000000dd01', 60);
select is((web_coupon_check('TEK100', 1000) ->> 'ok')::boolean, false, 'tek kullanımlık kod kullanılınca tekrar geçmez');
select is((web_order_paid('00000000-0000-0000-0000-00000000dd01', '{"method":"havale","amount":900}') ->> 'ok')::boolean, true, 'kodlu sipariş satışa çevrildi');
select is((select sum(i.discount) from sale_accessory_items i join web_orders w on w.sale_id = i.sale_id where w.id = '00000000-0000-0000-0000-00000000dd01'), 100::numeric, 'kod indirimi kalemlere dağıtıldı (100)');
select is((select i.discount from sale_accessory_items i join web_orders w on w.sale_id = i.sale_id where w.id = '00000000-0000-0000-0000-00000000dd01' and i.accessory_id = '00000000-0000-0000-0000-0000000000e1'), 60::numeric, 'kılıfa liste fiyatı oranında 60');

-- ---------- Mağazada ödeme ----------
select throws_like($$ insert into web_orders (pay_method, contact_id, total, delivery) values ('magaza', '00000000-0000-0000-0000-0000000000c1', 100, 'kargo') $$, '%magaza_check%', 'mağazada ödeme yalnız mağazadan teslimde');
insert into web_orders (id, pay_method, contact_id, subtotal, total, delivery, customer)
values ('00000000-0000-0000-0000-00000000dd02', 'magaza', '00000000-0000-0000-0000-0000000000c1', 600, 600, 'magaza', '{"name":"Site Müşterisi"}');
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values
  ('00000000-0000-0000-0000-00000000dd02', 1, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 1, 600);
select web_hold_create('00000000-0000-0000-0000-00000000dd02', 60 * 24);
select ok(exists (select 1 from notifications where ref_id = '00000000-0000-0000-0000-00000000dd02' and title like '%mağazada ödenecek%'), 'mağazada ödenecek sipariş bildirimi düştü');

set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b3","role":"authenticated"}';
set local role authenticated;
select throws_like($$ select web_order_store_paid('00000000-0000-0000-0000-00000000dd02', 'nakit') $$, '%yetkiniz yok%', 'yetkisi olmayan mağazada ödendi diyemez');
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
set local role authenticated;
select throws_like($$ select web_order_store_paid('00000000-0000-0000-0000-00000000dd02', 'kredi') $$, '%Ödeme şeklini seçin%', 'geçersiz ödeme şekli reddedilir');
select throws_like($$ select web_order_convert('00000000-0000-0000-0000-00000000dd02') $$, '%PayTR%', 'mağazada ödenecek sipariş havale onayıyla çevrilmez');
select is((web_order_store_paid('00000000-0000-0000-0000-00000000dd02', 'nakit') ->> 'ok')::boolean, true, 'müdür mağazada nakit ödendi dedi → satış yazıldı');
reset role;
select is((select method from sale_payments p join web_orders w on w.sale_id = p.sale_id where w.id = '00000000-0000-0000-0000-00000000dd02'), 'nakit', 'satış nakit ödemeyle yazıldı');

select * from finish();
rollback;
