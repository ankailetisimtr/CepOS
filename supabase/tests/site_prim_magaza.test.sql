-- 221 testleri: mağaza aksesuar cirosu (prim) site satışlarını saymaz; kişinin kendi cirosu değişmez. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(4);

insert into auth.users (id, email, aud, role) values
  ('00000000-0000-0000-0000-0000000006a1', 'web221@test.local', 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000006a2', 'personel221@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values
  ('00000000-0000-0000-0000-0000000006a1', 'Web Sitesi 221', 'staff', true),
  ('00000000-0000-0000-0000-0000000006a2', 'Test Personel 221', 'staff', true)
  on conflict (id) do update set full_name = excluded.full_name, active = true;
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000006e1', 'Prim Kılıfı', 'Kılıf', 500, 20);

-- başka hiçbir satışın olmadığı bir gün: mağazada 3 × 500, sitede 2 × 500
insert into sales (id, staff_id, sale_no, total, channel, sold_at) values
  ('00000000-0000-0000-0000-0000000006b1', '00000000-0000-0000-0000-0000000006a2', 'S-T221A', 1500, 'magaza', '2030-01-15 12:00+03'),
  ('00000000-0000-0000-0000-0000000006b2', '00000000-0000-0000-0000-0000000006a1', 'S-T221B', 1000, 'site', '2030-01-15 13:00+03');
insert into sale_accessory_items (sale_id, accessory_id, qty, unit_price, discount) values
  ('00000000-0000-0000-0000-0000000006b1', '00000000-0000-0000-0000-0000000006e1', 3, 500, 0),
  ('00000000-0000-0000-0000-0000000006b2', '00000000-0000-0000-0000-0000000006e1', 2, 500, 0);

select is(_prim_acc_ciro('2030-01-15', '2030-01-15', null), 1500::numeric, 'mağaza aksesuar cirosu (prim) site satışını saymaz');
select is(_prim_acc_ciro('2030-01-15', '2030-01-15', '00000000-0000-0000-0000-0000000006a2'), 1500::numeric, 'personelin kendi aksesuar cirosu aynen');
select is(_prim_acc_ciro('2030-01-15', '2030-01-15', '00000000-0000-0000-0000-0000000006a1'), 1000::numeric, 'kişi verilince o kişinin satışları eskisi gibi sayılır');
select is(has_function_privilege('authenticated', 'public._prim_acc_ciro(date, date, uuid)', 'execute'), false, 'prim yardımcısı personele kapalı kalır');

select * from finish();
rollback;
