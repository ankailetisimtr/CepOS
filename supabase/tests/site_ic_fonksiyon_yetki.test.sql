-- 219 testleri: _site_acc_fits personele kapalı, onu kullanan herkese açık fonksiyonlar çalışır. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(4);

select is(has_function_privilege('authenticated', 'public._site_acc_fits(uuid, text, text)', 'execute'), false, 'personel _site_acc_fits çalıştıramaz');
select is(has_function_privilege('anon', 'public._site_acc_fits(uuid, text, text)', 'execute'), false, 'ziyaretçi _site_acc_fits çalıştıramaz');

set local role anon;
select lives_ok($$select accessory_catalog_public('{"brand":"Apple","model":"iPhone 15"}'::jsonb)$$, 'aksesuar kataloğu model süzgeciyle çalışır');
select lives_ok($$select site_packages_public('Apple', 'iPhone 15')$$, 'paketler model süzgeciyle çalışır');
reset role;

select * from finish();
rollback;
