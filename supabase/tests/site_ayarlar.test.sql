-- 207 site başlangıç ayarları testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(5);
select is((select value #>> '{}' from site_settings where key = 'puan_kargo_payi_gun'), '3', 'puan kargo payı 3 gün');
select ok(exists (select 1 from accessories a join site_settings s on s.key = 'kargo_hizmet_id' and a.id = (s.value #>> '{}')::uuid
                   where a.is_service and a.active and a.name = 'Kargo ücreti (site)'), 'kargo hizmet ürünü açık ve ayara bağlı');
select is((select count(*)::int from accessories where name = 'Kargo ücreti (site)'), 1, 'kargo ürünü bir kez açıldı');
select is((select kind from cash_accounts where code = 'paytr'), 'gecis', 'PayTR aktarım bekleyen hesabı var');
select ok(not exists (select 1 from accessory_catalog c join site_settings s on s.key = 'kargo_hizmet_id' and c.accessory_id = (s.value #>> '{}')::uuid),
          'kargo ürünü site kataloğunda listelenmez');
select * from finish();
rollback;
