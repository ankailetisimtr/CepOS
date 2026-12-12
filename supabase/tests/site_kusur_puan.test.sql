-- Sitede kusur haritası ve puan önizlemesi (211) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(18);

insert into app_settings (key, value) values ('catalog', '{"on":true}') on conflict (key) do update set value = excluded.value;
insert into campaigns (kind, name, active, rules) values ('sadakat', 'Sadakat', true, '{"mode":"yuzde","pct_dev":1,"pct_acc":3,"kons":false}')
  on conflict (kind) do update set active = true, rules = excluded.rules;
insert into products (id, cat, sub, model, imei, status, target_price, buy_date, owner) values
  ('00000000-0000-0000-0000-00000000f101', 'Akıllı Telefon', 'Yenilenmiş (AF)', 'iPhone 13 128 GB', '356111111111113', 'stokta', 21500, '2026-12-01', 'anka'),
  ('00000000-0000-0000-0000-00000000f102', 'Akıllı Telefon', '2.El', 'iPhone 12 64 GB', '356111111111121', 'stokta', 11500, '2026-12-01', 'anka'),
  ('00000000-0000-0000-0000-00000000f103', 'Akıllı Telefon', '2.El', 'iPhone 11 64 GB', '356111111111139', 'satildi', 9000, '2026-12-01', 'anka');
insert into catalog_items (product_id, published) values
  ('00000000-0000-0000-0000-00000000f101', true), ('00000000-0000-0000-0000-00000000f102', false), ('00000000-0000-0000-0000-00000000f103', true);
insert into accessories (id, name, category, sale_price, stock_qty) values
  ('00000000-0000-0000-0000-00000000f201', 'Test Kaplama', 'Kaplama', 899.90, 3),
  ('00000000-0000-0000-0000-00000000f202', 'Test Kordon', 'Kordon', 300, 3);
insert into accessory_catalog (accessory_id, published) values ('00000000-0000-0000-0000-00000000f201', true), ('00000000-0000-0000-0000-00000000f202', true);

-- sütun ve biçim kuralı
select is((select defects from catalog_items where product_id = '00000000-0000-0000-0000-00000000f101'), '[]'::jsonb, 'mevcut kayıtlarda kusur listesi boş başlar');
select lives_ok($$ update catalog_items set defects = '[{"y":"arka","t":"Arka kasada kılcal çizik","n":"Yalnız ışık altında"},{"y":"yan","t":"Çerçevede ufak vuruk"}]' where product_id = '00000000-0000-0000-0000-00000000f101' $$, 'geçerli kusur notları kaydedilir');
select throws_ok($$ update catalog_items set defects = '[{"y":"ust","t":"x"}]' where product_id = '00000000-0000-0000-0000-00000000f102' $$, '23514', null, 'bilinmeyen yer reddedilir');
select throws_ok($$ update catalog_items set defects = '[{"y":"on","t":""}]' where product_id = '00000000-0000-0000-0000-00000000f102' $$, '23514', null, 'boş başlık reddedilir');
select throws_ok($$ update catalog_items set defects = '[{"y":"on","t":"x","foto":"y"}]' where product_id = '00000000-0000-0000-0000-00000000f102' $$, '23514', null, 'bilinmeyen alan reddedilir');
select throws_ok($$ update catalog_items set defects = (select jsonb_agg(jsonb_build_object('y','on','t','k'||g)) from generate_series(1,11) g) where product_id = '00000000-0000-0000-0000-00000000f102' $$, '23514', null, '10 satırdan fazlası reddedilir');
select throws_ok($$ update catalog_items set defects = '{"y":"on"}' where product_id = '00000000-0000-0000-0000-00000000f102' $$, '23514', null, 'liste olmayan değer reddedilir');

-- herkese açık okuma
set local role anon;
select is(jsonb_array_length(site_device_defects_public('00000000-0000-0000-0000-00000000f101')), 2, 'yayındaki cihazın kusurları okunur');
select is(site_device_defects_public('00000000-0000-0000-0000-00000000f102'), '[]'::jsonb, 'yayında olmayan cihazın kusurları gizli');
select is(site_device_defects_public('00000000-0000-0000-0000-00000000f103'), '[]'::jsonb, 'satılmış cihazın kusurları gizli');

-- puan önizlemesi (yüzde kuralı)
select is(site_points_preview('cihaz', '00000000-0000-0000-0000-00000000f101') ->> 'points', '215', 'cihaz: 21.500 ₺ × %1 = 215 puan');
select is(site_points_preview('aksesuar', '00000000-0000-0000-0000-00000000f201') ->> 'points', '26', 'aksesuar: 899,90 ₺ × %3 = 26 puan (aşağı yuvarlanır)');
select ok(site_points_preview('cihaz', '00000000-0000-0000-0000-00000000f102') -> 'points' = 'null'::jsonb, 'yayında olmayan cihaza puan gösterilmez');
reset role;

insert into loyalty_items (list, ref_type, ref) values ('haric', 'acc_kategori', 'Kordon');
insert into loyalty_items (list, ref_type, ref) values ('haric', 'cihaz', '00000000-0000-0000-0000-00000000f101');
set local role anon;
select ok(site_points_preview('aksesuar', '00000000-0000-0000-0000-00000000f202') -> 'points' = 'null'::jsonb, 'puan dışı kategorideki ürüne puan gösterilmez');
select ok(site_points_preview('cihaz', '00000000-0000-0000-0000-00000000f101') -> 'points' = 'null'::jsonb, 'puan dışı bırakılan cihaza puan gösterilmez');
reset role;

update campaigns set rules = '{"mode":"sabit","fix_amount":100,"fix_points":1}' where kind = 'sadakat';
set local role anon;
select is(site_points_preview('aksesuar', '00000000-0000-0000-0000-00000000f201') ->> 'points', '8', 'sabit kural: her 100 ₺ için 1 puan');
reset role;

update campaigns set active = false where kind = 'sadakat';
set local role anon;
select is(site_points_preview('aksesuar', '00000000-0000-0000-0000-00000000f201') ->> 'on', 'false', 'program kapalıyken puan gösterilmez');
reset role;

select ok(exists (select 1 from app_settings where key = 'site_kusur_v'), 'kusur notu ekran işareti kuruldu');

select * from finish();
rollback;
