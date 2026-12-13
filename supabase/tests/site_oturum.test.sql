-- 217 testleri: site hesabı hiç yokken de geçersiz oturum reddedilir. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(7);

-- hesap tablosu boşken (canlıdaki ilk durum)
delete from site_sessions; delete from site_point_holds; delete from site_accounts;
select throws_ok($$select site_account_info('gecersiz-anahtar-gecersiz-anahtar-gecersiz')$$, 'P0001', 'OTURUM: Oturum süresi doldu, yeniden giriş yapın', 'boş tabloda hesap bilgisi reddedilir');
select throws_ok($$select site_account_update('gecersiz-anahtar-gecersiz-anahtar-gecersiz', '{}'::jsonb)$$, 'P0001', 'OTURUM: Oturum süresi doldu, yeniden giriş yapın', 'boş tabloda güncelleme reddedilir');
select throws_ok($$select site_orders('gecersiz-anahtar-gecersiz-anahtar-gecersiz')$$, 'P0001', 'OTURUM: Oturum süresi doldu, yeniden giriş yapın', 'boş tabloda siparişler reddedilir');
select throws_ok($$select site_portal_session('x')$$, 'P0001', 'OTURUM: Giriş yapın', 'kısa anahtar reddedilir');

-- geçerli oturumla eskisi gibi çalışır
create temp table kc as select web_contact_for('05550000401', 'Oturum Testi', null) as c1;
insert into site_accounts (id, contact_id, phone) select '00000000-0000-0000-0000-0000000004a1', c1, '5550000401' from kc;
create temp table tk as select (_site_session('00000000-0000-0000-0000-0000000004a1', null) ->> 'token') as t;
select is(site_account_info((select t from tk)) ->> 'name', 'Oturum Testi', 'geçerli oturumda hesap bilgisi gelir');
select is(site_account_update((select t from tk), '{"email":"oturum@ornek.com"}'::jsonb) is not null, true, 'geçerli oturumda güncelleme çalışır');
select is((select email from contacts where id = (select c1 from kc)), 'oturum@ornek.com', 'e-posta kaydedildi');

select * from finish();
rollback;
