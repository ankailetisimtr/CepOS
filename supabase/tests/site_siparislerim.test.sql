-- Hesabım (215) testleri: siparişler ve portal oturumu. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(10);

create temp table kc as select web_contact_for('05550000301', 'Hesap Sahibi', null) as c1, web_contact_for('05550000302', 'Başkası', null) as c2;
insert into site_accounts (id, contact_id, phone) select '00000000-0000-0000-0000-0000000002a1', c1, '5550000301' from kc;
create temp table tk as select (_site_session('00000000-0000-0000-0000-0000000002a1', null) ->> 'token') as t;
grant select on tk to public;

insert into web_orders (id, pay_method, contact_id, customer, total, created_at)
  select '00000000-0000-0000-0000-0000000002e1'::uuid, 'havale', c1, '{"name":"Hesap Sahibi","phone":"5550000301"}'::jsonb, 100, now() - interval '2 days' from kc
  union all select '00000000-0000-0000-0000-0000000002e2', 'havale', null, '{"name":"Misafir","phone":"0555 000 03 01"}', 200, now() - interval '1 day'
  union all select '00000000-0000-0000-0000-0000000002e3', 'havale', c2, '{"name":"Başkası","phone":"5550000302"}', 300, now() from kc;
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price)
  select '00000000-0000-0000-0000-0000000002e1', 1, 'aksesuar', id, 'Kılıf', 2, 50 from accessories limit 1;

select is(jsonb_array_length(site_orders((select t from tk))), 2, 'hesabın kaydına bağlı ve aynı telefonla verilen (misafir) siparişler gelir');
select is(site_orders((select t from tk)) -> 0 ->> 'id', '00000000-0000-0000-0000-0000000002e2', 'yeniden eskiye');
select ok(not (site_orders((select t from tk))::text like '%0000000002e3%'), 'başkasının siparişi gelmez');
select is(jsonb_array_length(site_orders((select t from tk), 1)), 1, 'sınır uygulanır');
select throws_ok($$select site_orders('gecersiz-anahtar-gecersiz-anahtar-gecersiz')$$, 'P0001', 'OTURUM: Oturum süresi doldu, yeniden giriş yapın', 'geçersiz oturum reddedilir');
-- portal oturumu: üye değilken açılmaz; sadakat açık ve üye olunca aynı anahtarla açılır
insert into campaigns (kind, name, active) values ('sadakat', 'Sadakat', true) on conflict (kind) do update set active = true;
select is(site_portal_session((select t from tk)) ->> 'ok', 'false', 'üye olmayan hesapta portal oturumu açılmaz');
insert into loyalty_members (id, contact_id, phone) select '00000000-0000-0000-0000-0000000002b1', c1, '5550000301' from kc;
update site_accounts set member_id = '00000000-0000-0000-0000-0000000002b1' where id = '00000000-0000-0000-0000-0000000002a1';
select is(site_portal_session((select t from tk)) ->> 'ok', 'true', 'üye olunca portal oturumu açılır');
select lives_ok($$select ly_portal_info((select t from tk))$$, 'aynı anahtarla portal bilgisi okunur');
select is(site_portal_session((select t from tk)) ->> 'ok', 'true', 'ikinci çağrı da sorunsuz (tekrar oturum açmaz)');

set local role anon;
select throws_ok($$select site_orders('x')$$, '42501', null, 'tarayıcı doğrudan çağıramaz');
reset role;

select * from finish();
rollback;
