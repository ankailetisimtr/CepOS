-- 220 testleri: Web Sitesi (sistem hesabı) personel raporlarında görünmez; mağaza hedefi site satışlarını saymaz;
-- gerçek çalışanların sonuçları değişmez. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(28);

insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000005a0', 'sahip220@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000005a1', 'web220@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000005a2', 'personel220@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000005a0', 'Test Sahip 220', 'owner', true),
  ('00000000-0000-0000-0000-0000000005a1', 'Web Sitesi 220', 'staff', true),
  ('00000000-0000-0000-0000-0000000005a2', 'Test Personel 220', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, role = excluded.role, active = true;

-- ---------- sistem hesabı listesi Web Sitesi personeli seçimiyle eşitlenir ----------
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000005a1"') on conflict (key) do update set value = excluded.value;
select ok((select value::jsonb ? '00000000-0000-0000-0000-0000000005a1' from app_settings where key = 'sistem_hesaplari'), 'seçilen Web Sitesi personeli sistem hesabı olur');
select is(_sistem_hesabi('00000000-0000-0000-0000-0000000005a1'), true, 'Web Sitesi sistem hesabı');
select is(_sistem_hesabi('00000000-0000-0000-0000-0000000005a2'), false, 'gerçek personel sistem hesabı değil');
select is(_sistem_hesabi(null), false, 'boş kimlik sistem hesabı değil');
select is(has_function_privilege('authenticated', 'public._sistem_hesabi(uuid)', 'execute'), false, 'personel sistem hesabı yardımcısını çalıştıramaz');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prosecdef and p.proname in ('_sistem_hesabi', '_sistem_hesap_esitle', '_cat_actuals_magaza')
              and has_function_privilege('authenticated', p.oid, 'execute')), 0, 'yeni iç fonksiyonlar personele kapalı (Sistem durumu uyarı vermez)');

-- satışlar: mağazada 1.000 ₺ (personel), sitede 400 ₺ (Web Sitesi)
insert into sales (id, staff_id, sale_no, total, channel) values
  ('00000000-0000-0000-0000-0000000005b1', '00000000-0000-0000-0000-0000000005a2', 'S-T220A', 1000, 'magaza'),
  ('00000000-0000-0000-0000-0000000005b2', '00000000-0000-0000-0000-0000000005a1', 'S-T220B', 400, 'site');
delete from targets where staff_id is null and month = date_trunc('month', local_date(now()))::date;
insert into targets (staff_id, month, monthly_amount) values (null, date_trunc('month', local_date(now()))::date, 5000);
-- hedef hesabını yalnız bu testin satışları belirlesin (yerel veritabanında kalan eski satışlar sayılmasın; sonda geri alınır)
update sales set status = 'iptal' where id not in ('00000000-0000-0000-0000-0000000005b1', '00000000-0000-0000-0000-0000000005b2')
  and local_date(sold_at) >= date_trunc('month', local_date(now()))::date;

set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000005a0","role":"authenticated"}';
set local role authenticated;

-- ---------- personel raporları ----------
create temp table ts as select team_summary(local_date(now()), local_date(now())) as v;
select ok(not exists (select 1 from jsonb_array_elements((select v from ts)) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'Ekip performansında Web Sitesi yok');
select is((select (e ->> 'sales_total')::numeric from jsonb_array_elements((select v from ts)) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a2'), 1000::numeric, 'personelin satışı aynen görünür');

create temp table tp as select target_progress(local_date(now())) as v;
select ok(not exists (select 1 from jsonb_array_elements((select v from tp)) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'Ekip hedeflerinde Web Sitesi yok');
select is((select (e ->> 'month_total')::numeric from jsonb_array_elements((select v from tp)) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a2'), 1000::numeric, 'personel hedef gerçekleşmesi değişmez');
select is((select (e ->> 'month_total')::numeric from jsonb_array_elements((select v from tp)) e where (e ->> 'is_store')::boolean), 1000::numeric, 'mağaza hedefi site satışını saymaz (ciro)');
select is((select (e ->> 'month_count')::int from jsonb_array_elements((select v from tp)) e where (e ->> 'is_store')::boolean), 1, 'mağaza hedefi site satışını saymaz (adet)');
select is((select (e ->> 'today_total')::numeric from jsonb_array_elements((select v from tp)) e where (e ->> 'is_store')::boolean), 1000::numeric, 'mağaza günlük hedefi site satışını saymaz');

create temp table tc as select target_cat_progress(local_date(now())) as v;
select ok(not exists (select 1 from jsonb_array_elements((select v from tc)) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'kategori hedeflerinde Web Sitesi yok');
select ok(exists (select 1 from jsonb_array_elements((select v from tc)) e where (e ->> 'is_store')::boolean), 'mağaza kategori hedefi satırı var');

select ok(not exists (select 1 from jsonb_array_elements(staff_overview()) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'Personel listesinde Web Sitesi yok');
select ok(exists (select 1 from jsonb_array_elements(staff_overview()) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a2'), 'Personel listesinde gerçek personel var');
select ok(not exists (select 1 from jsonb_array_elements(staff_work_days(local_date(now()))) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'çalışma günlerinde Web Sitesi yok');
select ok(not exists (select 1 from jsonb_array_elements(coalesce(staff_scorecard(local_date(now())) -> 'staff', '[]')) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'karnede Web Sitesi yok');

-- ---------- Web Sitesi › Rapor ----------
reset role;
delete from web_order_events; delete from web_order_lines; update sales set web_order_id = null where web_order_id is not null; delete from stock_holds; delete from web_orders;
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000005e1', 'Rapor Kılıfı', 'Kılıf', 500, 9);
insert into web_orders (id, status, pay_method, delivery, subtotal, discount, points_used, shipping_fee, total, coupon_code, paid_at) values
  ('00000000-0000-0000-0000-0000000005c1', 'kargoda', 'kart', 'kargo', 1000, 100, 50, 0, 850, 'YILBASI', now()),
  ('00000000-0000-0000-0000-0000000005c2', 'odeme_bekliyor', 'havale', 'kargo', 300, 0, 0, 89.9, 389.9, null, null),
  ('00000000-0000-0000-0000-0000000005c3', 'iptal', 'havale', 'kargo', 200, 0, 0, 0, 200, null, null);
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values
  ('00000000-0000-0000-0000-0000000005c1', 1, 'aksesuar', '00000000-0000-0000-0000-0000000005e1', 'Rapor Kılıfı', 2, 500);
insert into web_order_events (order_id, status_from, status_to, note, actor) values
  ('00000000-0000-0000-0000-0000000005c3', 'odeme_bekliyor', 'iptal', 'Ödeme süresi doldu; stok bırakıldı', 'sistem');
set local role authenticated;
create temp table sr as select site_rapor(local_date(now()), local_date(now())) as v;
select is(((select v from sr) ->> 'siparis')::int, 3, 'rapor: tüm siparişler');
select is(((select v from sr) ->> 'ciro')::numeric, 850::numeric, 'rapor: ciro yalnız gerçekleşen siparişler');
select is(((select v from sr) ->> 'sure_doldu')::int, 1, 'rapor: süresi dolan havale siparişi');
select is(((select v from sr) ->> 'bekleyen')::int, 1, 'rapor: ödeme bekleyen');
select is(((select v from sr) #>> '{kodlar,0,k}'), 'YILBASI', 'rapor: kullanılan indirim kodu');
select is(((select v from sr) #>> '{urunler,0,q}')::int, 2, 'rapor: en çok satan ürün adedi');
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000005a2","role":"authenticated"}';
set local role authenticated;
select throws_ok($$select site_rapor(local_date(now()), local_date(now()))$$, 'P0001', 'Web sitesi raporunu görme yetkiniz yok', 'yetkisiz personel raporu göremez');
reset role;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000005a0","role":"authenticated"}';

-- ---------- seçim kaldırılınca liste boşalır, Web Sitesi yeniden görünür (eski davranış) ----------
delete from site_settings where key = 'web_staff_id';
select is((select value from app_settings where key = 'sistem_hesaplari'), '[]', 'seçim kaldırılınca sistem hesabı listesi boşalır');
set local role authenticated;
select ok(exists (select 1 from jsonb_array_elements(team_summary(local_date(now()), local_date(now()))) e where e ->> 'staff_id' = '00000000-0000-0000-0000-0000000005a1'), 'sistem hesabı yokken davranış eskisi gibi');
reset role;

select * from finish();
rollback;
