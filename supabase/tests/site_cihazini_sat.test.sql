-- Sitede Cihazını Sat (216) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(17);

insert into app_settings (key, value) values ('trade_quote', '{"on": true}') on conflict (key) do update set value = excluded.value;
insert into price_refs (cat, model, model_key, storage_gb, base_price) values ('Akıllı Telefon', 'iPhone 13', _price_key('iPhone 13'), 128, 20000);
delete from site_settings where key in ('takas_bonus', 'cihaz_kargo');

create temp table cv as select '{"screen":"saglam","body":"10","battery":"iyi","faceid":"evet","camera":"saglam","other":"yok","repair":"hayir","box":"var"}'::jsonb as a,
  (local_date(now()) + 1)::text as gun;
grant select on cv to public;

-- bilgi
select is(site_trade_info() ->> 'kargo_on', 'false', 'kargo ayarı yokken kapalı');
select is((site_trade_info() ->> 'takas_bonus')::numeric, 0::numeric, 'bonus ayarı yokken 0');
insert into site_settings (key, value) values ('takas_bonus', '7.5'), ('cihaz_kargo', '{"on": true, "talimat": "Kargo firması X, anlaşma kodu Y"}');
select is(site_trade_info() ->> 'kargo_on', 'true', 'kargo açık ve talimat yazılıysa açık');
select is((site_trade_info() ->> 'takas_bonus')::numeric, 7.5, 'bonus ayardan okunur');
select ok(jsonb_array_length(site_trade_info() -> 'models') >= 1, 'model listesi mevcut değerlemeden gelir');

-- mağaza randevusu, nakit
create temp table r1 as select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '05550000501', 'kvkk', true,
  'cat', 'Akıllı Telefon', 'model', 'iPhone 13', 'gb', 128, 'answers', (select a from cv), 'visit_date', (select gun from cv), 'visit_slot', '10:00 - 13:00',
  'delivery', 'magaza', 'payout', 'nakit', 'ip', '203.0.113.9')) as r;
grant select on r1 to public;
select ok(((select r from r1) ->> 'high')::numeric > 0, 'fiyat aralığı hesaplanır');
select is((select channel || '/' || delivery || '/' || payout from trade_requests where req_no = (select r ->> 'no' from r1)), 'site/magaza/nakit', 'kanal, teslim ve ödeme yazılır');
select is((select bonus_pct from trade_requests where req_no = (select r ->> 'no' from r1)), null, 'nakitte bonus yok');
select ok((select ip_hash is not null from trade_requests where req_no = (select r ->> 'no' from r1)), 'IP özeti tutulur');

-- aynı cihaz için ikinci talep: mevcut güncellenir, kargo + takas
create temp table r2 as select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '0555 000 05 01', 'kvkk', true,
  'cat', 'Akıllı Telefon', 'model', 'iPhone 13', 'gb', 128, 'answers', (select a from cv), 'delivery', 'kargo', 'payout', 'takas')) as r;
grant select on r2 to public;
select is((select r ->> 'again' from r2), 'true', 'açık talep yenisini açmaz, günceller');
select is((select delivery || '/' || payout || '/' || bonus_pct from trade_requests where req_no = (select r ->> 'no' from r2)), 'kargo/takas/7.5', 'kargo, takas ve bonus güncellenir');
select is((select r ->> 'kargo_talimat' from r2), 'Kargo firması X, anlaşma kodu Y', 'kargo talimatı döner');

-- hatalar
select throws_ok($$select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '05550000502', 'kvkk', true, 'cat', 'Akıllı Telefon',
  'model', 'Bilinmeyen Model', 'gb', 128, 'answers', (select a from cv), 'delivery', 'kargo'))$$, 'P0001',
  'Bu cihaz için şu an online teklif veremiyoruz; mağazamızı arayabilirsin', 'listede olmayan model reddedilir');
select throws_ok($$select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '05550000502', 'kvkk', true, 'cat', 'Akıllı Telefon',
  'model', 'iPhone 13', 'gb', 128, 'answers', (select a from cv), 'delivery', 'magaza'))$$, 'P0001', 'Mağazaya geleceğin günü seç', 'mağazada randevu günü zorunlu');
update site_settings set value = '{"on": false, "talimat": "x"}' where key = 'cihaz_kargo';
select throws_ok($$select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '05550000502', 'kvkk', true, 'cat', 'Akıllı Telefon',
  'model', 'iPhone 13', 'gb', 128, 'answers', (select a from cv), 'delivery', 'kargo'))$$, 'P0001',
  'Kargo ile gönderim şu an kapalı; mağazaya getirmeyi seç', 'kargo kapalıyken kargo seçilemez');
select throws_ok($$select site_trade_create(jsonb_build_object('name', 'Deneme Satıcı', 'phone', '05550000502', 'kvkk', false))$$, 'P0001',
  'Devam etmek için onay kutusunu işaretle', 'onay zorunlu');

set local role anon;
select throws_ok($$select site_trade_create('{}'::jsonb)$$, '42501', null, 'tarayıcı doğrudan çağıramaz');
reset role;

select * from finish();
rollback;
