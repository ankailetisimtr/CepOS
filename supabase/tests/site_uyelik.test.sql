-- Site üyeliği, SMS girişi ve sitede puan kullanımı (208) testleri. Çalıştırma: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path to public, extensions;
select plan(36);

-- ---------- Hazırlık ----------
insert into cash_accounts (code, name, kind, sort) values ('nakit_gunluk', 'Günlük nakit', 'nakit', 1), ('havale', 'Havale', 'banka', 2) on conflict do nothing;
insert into auth.users (id, email, aud, role) values ('00000000-0000-0000-0000-0000000000b1', 'web@test.local', 'authenticated', 'authenticated');
insert into profiles (id, full_name, role, active) values ('00000000-0000-0000-0000-0000000000b1', 'Web Sitesi', 'staff', true)
  on conflict (id) do update set role = 'staff', active = true;
insert into role_permissions (role, permission, allowed) values ('staff', 'make_sale', true) on conflict (role, permission) do update set allowed = true;
insert into campaigns (kind, name, active, rules) values ('sadakat', 'Sadakat', true, '{"mode":"yuzde","pct_acc":10,"pct_dev":1,"min_use":10,"max_use_pct":50,"wait_days":0,"otp_on":true}')
  on conflict (kind) do update set active = true, rules = excluded.rules;
insert into site_settings (key, value) values ('web_staff_id', '"00000000-0000-0000-0000-0000000000b1"') on conflict (key) do update set value = excluded.value;
insert into accessories (id, name, category, sale_price, stock_qty) values ('00000000-0000-0000-0000-0000000000e1', 'Test Kılıf', 'Kılıf', 500, 10);

create temp table t (k text primary key, v jsonb);
grant all on t to service_role;

-- ---------- Yeni müşteri: kod → giriş (bilet) → üyelik (sadakat + İYS) ----------
set local role service_role;
insert into t values ('k1', site_otp_issue('{"phone":"0555 111 22 33","purpose":"site","ip":"1.2.3.4"}'));
select is((select v ->> 'to' from t where k = 'k1') is not null, true, 'kod üretildi');
select is((site_login(jsonb_build_object('phone', '05551112233', 'code', '000000')) ->> 'ok')::boolean, false, 'yanlış kod reddedilir');
insert into t values ('g1', site_login(jsonb_build_object('phone', '05551112233', 'code', (select v ->> 'code' from t where k = 'k1'))));
select is((select (v ->> 'signup')::boolean from t where k = 'g1'), true, 'hesabı olmayan için üyelik bileti döner');
select throws_like($$ select site_signup(jsonb_build_object('ticket', (select v ->> 'ticket' from t where k = 'g1'), 'name', 'Ayşe Test', 'consents', '{"uyelik":false}'::jsonb)) $$,
  '%KVKK%', 'üyelik + KVKK onayı zorunlu');
insert into t values ('s1', site_signup(jsonb_build_object('ticket', (select v ->> 'ticket' from t where k = 'g1'), 'name', 'Ayşe Test', 'email', 'ayse@test.local',
  'consents', '{"uyelik":true,"sadakat":true,"iys":true}'::jsonb, 'version', '2026-12', 'ip', '1.2.3.4')));
select ok(length((select v ->> 'token' from t where k = 's1')) >= 32, 'üyelikten sonra oturum anahtarı döner');
select is((select (v ->> 'member')::boolean from t where k = 's1'), true, 'sadakat onayıyla sadakat üyesi oldu');
reset role;
select ok(exists (select 1 from loyalty_members where phone = '5551112233'), 'sadakat üyeliği mağazanın üyelik fonksiyonuyla açıldı');
select is((select marketing_ok from contacts c join site_accounts a on a.contact_id = c.id where a.phone = '5551112233'), true, 'İYS onayı müşteri kaydına yazıldı');
select ok((select consents ? 'uyelik_kvkk' and consents ->> 'version' = '2026-12' from site_accounts where phone = '5551112233'), 'onaylar zaman ve sürümle saklandı');
select ok(exists (select 1 from loyalty_portal_sessions p join site_sessions s on s.token_hash = p.token_hash), 'aynı anahtarla portal oturumu da açıldı');
set local role service_role;
select is((site_account_info((select v ->> 'token' from t where k = 's1')) ->> 'name'), 'Ayşe Test', 'hesap bilgisi okunur');
select throws_like($$ select site_signup(jsonb_build_object('ticket', (select v ->> 'ticket' from t where k = 'g1'), 'name', 'Ayşe', 'consents', '{"uyelik":true}'::jsonb)) $$,
  '%süresi doldu%', 'aynı bilet ikinci kez kullanılamaz');

-- ---------- Sadakatsiz üyelik ----------
insert into t values ('k2', site_otp_issue('{"phone":"05552223344","purpose":"site","ip":"5.6.7.8"}'));
insert into t values ('g2', site_login(jsonb_build_object('phone', '05552223344', 'code', (select v ->> 'code' from t where k = 'k2'))));
insert into t values ('s2', site_signup(jsonb_build_object('ticket', (select v ->> 'ticket' from t where k = 'g2'), 'name', 'Mehmet Test', 'consents', '{"uyelik":true}'::jsonb)));
select is((select (v ->> 'member')::boolean from t where k = 's2'), false, 'sadakat onayı vermeyen de üye olur (sadakatsiz)');
reset role;
select ok(not exists (select 1 from loyalty_members where phone = '5552223344'), 'sadakat üyeliği açılmadı');
select is((select marketing_ok from contacts c join site_accounts a on a.contact_id = c.id where a.phone = '5552223344'), false, 'İYS onayı yok');
set local role service_role;
select is((site_account_update((select v ->> 'token' from t where k = 's2'), '{"sadakat":true}') ->> 'member')::boolean, true, 'Hesabım''dan sonradan sadakate katılır');
select is((site_account_update((select v ->> 'token' from t where k = 's2'), '{"iys":true}') ->> 'iys')::boolean, true, 'Hesabım''dan İYS izni açılır');

-- ---------- Mevcut hesapla tekrar giriş ----------
reset role;
update loyalty_otp set created_at = created_at - interval '11 minutes' where phone = '5551112233';
set local role service_role;
insert into t values ('k3', site_otp_issue('{"phone":"05551112233","purpose":"site"}'));
insert into t values ('g3', site_login(jsonb_build_object('phone', '05551112233', 'code', (select v ->> 'code' from t where k = 'k3'))));
select ok(length((select v ->> 'token' from t where k = 'g3')) >= 32 and not ((select v from t where k = 'g3') ? 'signup'), 'hesabı olan doğrudan giriş yapar');
select throws_like($$ select site_otp_issue('{"phone":"05551112233","purpose":"site"}') $$, '%1 dakika%', 'aynı numaraya 1 dakikada ikinci kod yok');
select lives_ok($$ select site_logout((select v ->> 'token' from t where k = 'g3')) $$, 'çıkış yapılır');
select throws_like($$ select site_account_info((select v ->> 'token' from t where k = 'g3')) $$, 'OTURUM:%', 'çıkıştan sonra oturum geçersiz');

-- ---------- IP sınırı ----------
reset role;
insert into loyalty_otp (phone, purpose, code_hash, expires_at, ip_hash)
  select '5559990000', 'site', '-', now(), _ly_hash('ip:9.9.9.9') from generate_series(1, 20);
set local role service_role;
select throws_like($$ select site_otp_issue('{"phone":"05553334455","purpose":"site","ip":"9.9.9.9"}') $$, '%bağlantıdan çok fazla%', 'aynı bağlantıdan saatte 20''den fazla kod yok');

-- ---------- Sitede puan kullanımı ----------
reset role;
insert into loyalty_ledger (member_id, kind, points, remaining, avail_at, note)
  select id, 'kazan', 300, 300, now() - interval '1 day', 'test bakiyesi' from loyalty_members where phone = '5551112233';
insert into web_orders (id, pay_method, contact_id, member_id, subtotal, total)
  select '00000000-0000-0000-0000-00000000aa01', 'kart', a.contact_id, a.member_id, 1000, 1000 from site_accounts a where a.phone = '5551112233';
insert into web_order_lines (order_id, line_no, kind, accessory_id, title, qty, unit_price) values ('00000000-0000-0000-0000-00000000aa01', 1, 'aksesuar', '00000000-0000-0000-0000-0000000000e1', 'Kılıf', 2, 500);
update loyalty_otp set created_at = created_at - interval '11 minutes' where phone = '5551112233';
set local role service_role;
select web_hold_create('00000000-0000-0000-0000-00000000aa01', 15);
insert into t values ('k4', site_otp_issue(jsonb_build_object('purpose', 'site_puan', 'token', (select v ->> 'token' from t where k = 's1'))));
select throws_like(format($$ select web_points_hold('00000000-0000-0000-0000-00000000aa01', %L, %L, 600) $$, (select v ->> 'token' from t where k = 's1'), (select v ->> 'code' from t where k = 'k4')),
  '%yetersiz%', 'bakiyeden fazla puan ayrılamaz');
select throws_like(format($$ select web_points_hold('00000000-0000-0000-0000-00000000aa01', %L, %L, 5) $$, (select v ->> 'token' from t where k = 's1'), (select v ->> 'code' from t where k = 'k4')),
  '%En az%', 'en az kullanım kuralı CepOS''tan okunur');
select is((web_points_hold('00000000-0000-0000-0000-00000000aa01', (select v ->> 'token' from t where k = 's1'), (select v ->> 'code' from t where k = 'k4'), 200) ->> 'total')::numeric,
  800::numeric, 'SMS koduyla 200 puan ayrıldı, tutar 800');
reset role;
select is(_ly_avail((select id from loyalty_members where phone = '5551112233')), 100, 'ayrılan puan bakiyeden düştü (300 → 100)');
set local role service_role;
-- başarısız ödeme → bırakılır
select web_hold_release('00000000-0000-0000-0000-00000000aa01', 'ödeme başarısız');
reset role;
select is(_ly_avail((select id from loyalty_members where phone = '5551112233')), 300, 'ödeme başarısız: puan geri geldi (300)');
select is((select total from web_orders where id = '00000000-0000-0000-0000-00000000aa01'), 1000::numeric, 'ödeme başarısız: tutar eski haline döndü');

-- yeniden dene ve öde → kesinleşir
update web_orders set status = 'odeme_bekliyor' where id = '00000000-0000-0000-0000-00000000aa01';
update loyalty_otp set created_at = created_at - interval '11 minutes' where phone = '5551112233';
set local role service_role;
select web_hold_create('00000000-0000-0000-0000-00000000aa01', 15);
insert into t values ('k5', site_otp_issue(jsonb_build_object('purpose', 'site_puan', 'token', (select v ->> 'token' from t where k = 's1'))));
select web_points_hold('00000000-0000-0000-0000-00000000aa01', (select v ->> 'token' from t where k = 's1'), (select v ->> 'code' from t where k = 'k5'), 200);
select is((web_order_paid('00000000-0000-0000-0000-00000000aa01', '{"method":"kart","amount":800}') ->> 'ok')::boolean, true, 'puanlı sipariş satışa çevrildi');
reset role;
select is((select s.ly_spent from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-00000000aa01'), 200, 'satışta 200 puan kullanıldı');
select is((select s.total from sales s join web_orders w on w.sale_id = s.id where w.id = '00000000-0000-0000-0000-00000000aa01'), 800::numeric, 'satış tutarı 800');
select is(_ly_avail((select id from loyalty_members where phone = '5551112233')), 100, 'puan bir kez düştü (100 kaldı)');
select ok(exists (select 1 from loyalty_ledger l join web_orders w on w.sale_id = l.sale_id where w.id = '00000000-0000-0000-0000-00000000aa01' and l.kind = 'harca' and l.points = -200),
  'puan harcaması sadakat geçmişine yazıldı');
select is((select status from site_point_holds where order_id = '00000000-0000-0000-0000-00000000aa01' and status <> 'birakildi'), 'kesinlesti', 'puan ayırması kesinleşti');

-- ---------- Güvenlik ----------
set local role anon;
select throws_ok($$ select site_otp_issue('{"phone":"05551112233","purpose":"site"}') $$, '42501', null, 'tarayıcı (anon) kod fonksiyonunu doğrudan çağıramaz');
select throws_ok($$ select count(*) from site_accounts $$, '42501', null, 'anon site hesaplarını okuyamaz');
reset role;

select * from finish();
rollback;
