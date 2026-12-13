-- Site sipariş e-postaları (214) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(14);

insert into web_orders (id, pay_method, delivery, customer, total) values
  ('00000000-0000-0000-0000-0000000001a1', 'havale', 'kargo', '{"name":"A","phone":"5550000001","email":"a@test.local"}', 100),
  ('00000000-0000-0000-0000-0000000001a2', 'havale', 'magaza', '{"name":"B","phone":"5550000002"}', 100),
  ('00000000-0000-0000-0000-0000000001a3', 'havale', 'kargo', '{"name":"C","phone":"5550000003","email":"c@test.local"}', 100);
update web_orders set created_at = now() - interval '5 days' where id = '00000000-0000-0000-0000-0000000001a3';

select is((select count(*)::int from web_order_mail_due() where kind = 'alindi'), 1, 'yalnız e-postası olan, son 3 günde açılan sipariş için "alındı"');
select is((select order_id from web_order_mail_due() limit 1), '00000000-0000-0000-0000-0000000001a1'::uuid, 'doğru sipariş');

update web_orders set created_at = now() - interval '2 hours' where id = '00000000-0000-0000-0000-0000000001a1';
insert into web_order_events (order_id, status_from, status_to, note, created_at) values
  ('00000000-0000-0000-0000-0000000001a1', 'odeme_bekliyor', 'odendi', 'x', now() - interval '90 minutes'),
  ('00000000-0000-0000-0000-0000000001a1', 'odendi', 'odendi', 'SATIŞA ÇEVRİLEMEDİ — tekrar', now() - interval '80 minutes'),
  ('00000000-0000-0000-0000-0000000001a1', 'odendi', 'kargoda', null, now() - interval '60 minutes'),
  ('00000000-0000-0000-0000-0000000001a3', 'odeme_bekliyor', 'iptal', null, now() - interval '30 minutes');
select is((select array_agg(kind order by at, kind) from web_order_mail_due()), array['alindi', 'odendi', 'kargoda', 'iptal'], 'olaylar sırayla; aynı durumdaki tekrar olay ek e-posta üretmez');

select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'alindi', true, 're_1');
select is((select count(*)::int from web_order_mail_due() where kind = 'alindi'), 0, 'gönderilen tekrar gelmez');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'alindi', false, null, 'sonradan hata');
select is((select status from web_order_mails where kind = 'alindi'), 'gonderildi', 'gönderilmiş kayıt hatayla değişmez');

select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'odendi', false, null, 'Resend 500');
select is((select count(*)::int from web_order_mail_due() where kind = 'odendi'), 1, 'hatalı olan yeniden denenir');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'odendi', false, null, 'x');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'odendi', false, null, 'x');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'odendi', false, null, 'x');
select is((select tries from web_order_mails where kind = 'odendi'), 4, 'deneme sayısı artar');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'odendi', false, null, 'x');
select is((select count(*)::int from web_order_mail_due() where kind = 'odendi'), 0, '5 denemeden sonra bırakılır');
select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'kargoda', false, null, null, true);
select is((select status from web_order_mails where kind = 'kargoda'), 'atlandi', 'atlandı olarak yazılır');
select is((select count(*)::int from web_order_mail_due() where order_id = '00000000-0000-0000-0000-0000000001a1'), 0, 'atlanan gelmez');

update web_order_events set created_at = now() - interval '4 days' where order_id = '00000000-0000-0000-0000-0000000001a3';
select is((select count(*)::int from web_order_mail_due()), 0, '3 günden eski olaylar gelmez');
select throws_ok($$select web_order_mail_mark('00000000-0000-0000-0000-0000000001a1', 'yanlis', true)$$, '23514', null, 'bilinmeyen tür reddedilir');

set local role authenticated;
select throws_ok($$select web_order_mail_due()$$, '42501', null, 'personel/tarayıcı listeyi çağıramaz');
select is((select count(*)::int from web_order_mails), 0, 'yetkisiz personel kayıtları göremez');
reset role;

select * from finish();
rollback;
