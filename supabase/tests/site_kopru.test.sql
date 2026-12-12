-- Site siparişi → CepOS satışı köprüsü (206) uçtan uca testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(32);

-- ---------- Hazırlık ----------
insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2), ('pos', 'POS', 'banka', 3) on conflict do nothing;
insert into auth.users (id, email, aud, role) values ('00000000-0000-0000-0000-0000000000b1', 'web@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values ('00000000-0000-0000-0000-0000000000b1', 'Web Sitesi', 'staff', true)
  on conflict (id) do update set full_name = 'Web Sitesi', role = 'staff', active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true), ('staff', 'warranty_use', true)
  on conflict (role, permission) do update set allowed = true;
insert into staff_settings (profile_id, commission_rate) values ('00000000-0000-0000-0000-0000000000b1', 0) on conflict (profile_id) do update set commission_rate = 0;
insert into campaigns (kind, name, active) values ('koruma', 'Koruma', true), ('garanti', 'Garanti', true), ('sadakat', 'Sadakat', true)
  on conflict (kind) do update set active = true;

insert into accessories (id, name, category, sale_price, stock_qty) values
  ('00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 'Kılıf', 500, 5),
  ('00000000-0000-0000-0000-0000000000e2', 'Test Ekran Koruma', 'Ekran Koruma', 400, 5);
insert into accessories (id, name, category, sale_price, is_service) values
  ('00000000-0000-0000-0000-0000000000e8', 'Kargo ücreti', 'Hizmet', 0, true),
  ('00000000-0000-0000-0000-0000000000e9', 'Ömür Boyu Garanti Ekran', 'Garanti Paketi', 5000, true);
insert into site_settings (key, value) values
  ('web_staff_id', '"00000000-0000-0000-0000-0000000000b1"'), ('kargo_hizmet_id', '"00000000-0000-0000-0000-0000000000e8"'), ('puan_kargo_payi_gun', '5')
  on conflict (key) do update set value = excluded.value;

insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-0000000000d1', 'Telefon', 'Yenilenmiş', 'Test Telefon', '356000000000011', 'stokta', 'toptan');

insert into protection_packages (id, code, name, disc_type, disc_value, channel, active) values
  ('00000000-0000-0000-0000-0000000000f1', 'site_standart', 'Standart (Site)', 'fiyat', 700, 'site', true);
insert into protection_slots (id, package_id, name, qty, required) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', 'Kılıf', 1, true),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', 'Ekran koruma', 1, true);
insert into protection_slot_items (slot_id, ref_type, ref) values
  ('00000000-0000-0000-0000-0000000000a1', 'aksesuar', '00000000-0000-0000-0000-0000000000e1'),
  ('00000000-0000-0000-0000-0000000000a2', 'aksesuar', '00000000-0000-0000-0000-0000000000e2');
insert into warranty_types (code, name) values ('testekran', 'Test Ekran') on conflict do nothing;
insert into warranty_packages (id, code, service_id, parts) values
  ('00000000-0000-0000-0000-0000000000f2', 'test_ekran', '00000000-0000-0000-0000-0000000000e9', '[["testekran"]]');

-- ---------- Müşteri eşleme ----------
select lives_ok($$ select web_contact_for('0555 000 00 01', 'Site Müşterisi', 'musteri@test.local') $$, 'yeni müşteri açılır');
select is(web_contact_for('+90 555 000 0001', 'Başka Ad'), web_contact_for('05550000001', 'Site Müşterisi'), 'aynı telefon aynı müşteriye eşlenir');
select throws_like($$ select web_contact_for('123', 'Ad') $$, '%cep telefonu%', 'geçersiz telefon reddedilir');
insert into loyalty_members (id, contact_id, phone) values ('00000000-0000-0000-0000-0000000000c9', web_contact_for('05550000001', 'Site Müşterisi'), '5550000001');

-- ---------- A) Havale: cihaz + aksesuar ----------
insert into web_orders (id, pay_method, contact_id, subtotal, total)
values ('00000000-0000-0000-0000-000000000a01', 'havale', web_contact_for('05550000001', 'Site Müşterisi'), 21000, 21000);
insert into web_order_lines (order_id, line_no, kind, product_id, title, unit_price) values
  ('00000000-0000-0000-0000-000000000a01', 1, 'cihaz', '00000000-0000-0000-0000-0000000000d1', 'Test Telefon', 20000);
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values
  ('00000000-0000-0000-0000-000000000a01', 2, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 2, 500);
select web_hold_create('00000000-0000-0000-0000-000000000a01', 60 * 24);
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e1'), 3, 'A: ayırmada kılıf stoğu 5 → 3');

select is((web_order_paid('00000000-0000-0000-0000-000000000a01', '{"method":"havale","amount":21000,"actor":"personel"}') ->> 'ok')::boolean, true, 'A: havale siparişi satışa çevrildi');
select isnt((select sale_id from web_orders where id = '00000000-0000-0000-0000-000000000a01'), null, 'A: siparişe satış bağlandı');
select is((select status from web_orders where id = '00000000-0000-0000-0000-000000000a01'), 'odendi', 'A: sipariş durumu ödendi');
select is((select s.channel from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-000000000a01'), 'site', 'A: satış kanalı site');
select is((select s.staff_id from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-000000000a01'), '00000000-0000-0000-0000-0000000000b1'::uuid, 'A: satış Web Sitesi personeli adına');
select is((select s.total from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-000000000a01'), 21000::numeric, 'A: satış tutarı doğru');
select is((select status from products where id = '00000000-0000-0000-0000-0000000000d1'), 'satildi', 'A: cihaz satıldı');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e1'), 3, 'A: kılıf stoğu bir kez düştü (3)');
select is((select method from sale_payments p join web_orders w on w.sale_id = p.sale_id where w.id = '00000000-0000-0000-0000-000000000a01'), 'havale', 'A: ödeme türü havale');
select is((select account from cash_entries e join web_orders w on w.sale_id = e.ref_id where w.id = '00000000-0000-0000-0000-000000000a01' and e.type = 'satis'), 'havale', 'A: kasa hesabı havale');
select is((select count(*)::int from stock_holds where order_id = '00000000-0000-0000-0000-000000000a01' and status = 'satisa_dondu'), 2, 'A: ayırmalar satışa döndü');
select is((web_order_paid('00000000-0000-0000-0000-000000000a01', '{"method":"havale","amount":21000}') ->> 'ok')::boolean, false, 'A: aynı sipariş ikinci kez satışa çevrilmez');
select is((select count(*)::int from sales where web_order_id = '00000000-0000-0000-0000-000000000a01'), 1, 'A: tek satış var');

-- ---------- B) Kart: koruma paketi + garanti + kargo + sadakat üyesi ----------
insert into web_orders (id, pay_method, contact_id, member_id, subtotal, shipping_fee, total)
values ('00000000-0000-0000-0000-000000000b01', 'kart', web_contact_for('05550000001', 'Site Müşterisi'), '00000000-0000-0000-0000-0000000000c9', 5700, 50, 5750);
insert into web_order_lines (id, order_id, line_no, kind, package_id, title, unit_price) values
  ('00000000-0000-0000-0000-000000000b11', '00000000-0000-0000-0000-000000000b01', 1, 'paket', '00000000-0000-0000-0000-0000000000f1', 'Standart paket', 700);
insert into web_order_lines (order_id, line_no, kind, parent_id, accessory_id, title, qty, unit_price, meta) values
  ('00000000-0000-0000-0000-000000000b01', 2, 'aksesuar', '00000000-0000-0000-0000-000000000b11', '00000000-0000-0000-0000-0000000000e1', 'Kılıf', 1, 500, '{"slot":"00000000-0000-0000-0000-0000000000a1"}'),
  ('00000000-0000-0000-0000-000000000b01', 3, 'aksesuar', '00000000-0000-0000-0000-000000000b11', '00000000-0000-0000-0000-0000000000e2', 'Ekran', 1, 400, '{"slot":"00000000-0000-0000-0000-0000000000a2"}');
insert into web_order_lines (order_id, line_no, kind, warranty_package_id, title, unit_price, meta) values
  ('00000000-0000-0000-0000-000000000b01', 4, 'garanti', '00000000-0000-0000-0000-0000000000f2', 'Ömür Boyu Garanti Ekran', 5000, '{"imei":"356111111111113","device":"Apple iPhone 15"}');
select web_hold_create('00000000-0000-0000-0000-000000000b01', 15);

select is((web_order_paid('00000000-0000-0000-0000-000000000b01', '{"method":"kart","amount":5750,"paytr_oid":"TESTB01","actor":"paytr"}') ->> 'ok')::boolean, true, 'B: kart siparişi satışa çevrildi');
select is((select s.total from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-000000000b01'), 5750::numeric, 'B: satış tutarı (paket indirimi + kargo) doğru');
select is((select method from sale_payments p join web_orders w on w.sale_id = p.sale_id where w.id = '00000000-0000-0000-0000-000000000b01'), 'paytr', 'B: ödeme türü paytr');
select is((select account from cash_entries e join web_orders w on w.sale_id = e.ref_id where w.id = '00000000-0000-0000-0000-000000000b01' and e.type = 'satis'), 'paytr', 'B: kasa hesabı PayTR (POS''a karışmadı)');
select is((select count(*)::int from protection_sales p join web_orders w on w.sale_id = p.sale_id where w.id = '00000000-0000-0000-0000-000000000b01'), 1, 'B: koruma paketi satışı kaydedildi');
select is((select sum(i.discount) from sale_accessory_items i join web_orders w on w.sale_id = i.sale_id where w.id = '00000000-0000-0000-0000-000000000b01'), 200::numeric, 'B: paket indirimi ürünlere dağıtıldı (200)');
select is((select count(*)::int from warranties where imei = '356111111111113' and status = 'aktif'), 1, 'B: Ömür Boyu Garanti kaydı açıldı');
select is((select s.loyalty_member from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-000000000b01'), '00000000-0000-0000-0000-0000000000c9'::uuid, 'B: satış sadakat üyesine bağlandı');
select ok(not exists (select 1 from loyalty_ledger l join web_orders w on w.sale_id = l.sale_id where w.id = '00000000-0000-0000-0000-000000000b01'
                       and l.kind in ('kazan', 'hosgeldin') and l.avail_at < now() + interval '19 days'), 'B: site puanı en erken 14 + 5 gün sonra kullanılabilir');
select is((select stock_qty from accessories where id = '00000000-0000-0000-0000-0000000000e2'), 4, 'B: ekran koruma stoğu bir kez düştü (4)');

-- ---------- C) Tutar uyuşmazlığı: para alındı ama satışa çevrilemedi ----------
insert into products (id, cat, sub, model, imei, status, buy_source) values
  ('00000000-0000-0000-0000-0000000000d2', 'Telefon', 'Sıfır', 'Test Telefon 2', '356000000000029', 'stokta', 'toptan');
insert into web_orders (id, pay_method, contact_id, total) values ('00000000-0000-0000-0000-000000000c01', 'kart', web_contact_for('05550000001', 'Site Müşterisi'), 30000);
insert into web_order_lines (order_id, line_no, kind, product_id, title, unit_price) values
  ('00000000-0000-0000-0000-000000000c01', 1, 'cihaz', '00000000-0000-0000-0000-0000000000d2', 'Test Telefon 2', 29000);
select web_hold_create('00000000-0000-0000-0000-000000000c01', 15);
select is((web_order_paid('00000000-0000-0000-0000-000000000c01', '{"method":"kart","amount":30000}') ->> 'ok')::boolean, false, 'C: uyuşmayan sipariş satışa çevrilmez');
select is((select status from web_orders where id = '00000000-0000-0000-0000-000000000c01'), 'odendi', 'C: sipariş ödendi olarak işaretlendi (para alındı)');
select ok(exists (select 1 from web_order_events where order_id = '00000000-0000-0000-0000-000000000c01' and note like 'SATIŞA ÇEVRİLEMEDİ%'), 'C: personel için uyarı yazıldı');
select is((select status from products where id = '00000000-0000-0000-0000-0000000000d2'), 'rezerve', 'C: ödenen cihaz başkasına satılamaz (rezerve kaldı)');

-- ---------- Güvenlik ----------
set local role anon;
select throws_ok($$ select web_order_paid('00000000-0000-0000-0000-000000000c01', '{}') $$, '42501', null, 'anon ödeme onayı veremez');
reset role;

select * from finish();
rollback;
