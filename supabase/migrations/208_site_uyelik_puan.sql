-- 208 · Site üyeliği, SMS ile giriş, sitede puan kullanımı  (E9)
-- Sahip kararları (12.12.2026):
--   * Site hesabı ayrıdır; sadakat programı İSTEĞE BAĞLI. Üç ayrı onay: üyelik + KVKK (zorunlu), sadakat, ticari ileti (İYS).
--   * Giriş: cep telefonu + SMS kodu (şifre yok); oturum 90 gün.
--   * Sitede puan kullanımı SMS onaylı; puan ödeme başlarken ayrılır, ödeme onayında kesinleşir,
--     başarısızlıkta / süre dolunca geri bırakılır.
-- Mevcut fonksiyonlar değişmez. Sadakat üyeliği mağazanın loyalty_join fonksiyonuyla, puan kullanımı
-- loyalty_sale ile yapılır (kurallar CepOS'tan okunur, sitede kopyalanmaz).

-- Yeni SMS kod amaçları: 'site' (giriş / üyelik), 'site_puan' (sitede puan kullanımı). Mevcut değerler aynen kalır.
alter table public.loyalty_otp drop constraint if exists loyalty_otp_purpose_check;
alter table public.loyalty_otp add constraint loyalty_otp_purpose_check
  check (purpose = any (array['kayit', 'kullanim', 'portal', 'kasa', 'test', 'yetkili', 'garanti', 'site', 'site_puan']));

create table if not exists public.site_accounts (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null unique references public.contacts (id),
  phone text not null unique check (phone ~ '^5[0-9]{9}$'),
  member_id uuid references public.loyalty_members (id) on delete set null,
  status text not null default 'aktif' check (status in ('aktif', 'kapali')),
  consents jsonb not null default '{}'::jsonb,   -- {uyelik_kvkk, sadakat, iys}: onay zamanları + metin sürümü
  created_at timestamptz not null default now(),
  last_login_at timestamptz
);

create table if not exists public.site_sessions (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.site_accounts (id) on delete cascade,
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  ip_hash text
);
create index if not exists site_sessions_account_idx on public.site_sessions (account_id);

create table if not exists public.site_point_holds (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.web_orders (id) on delete cascade,
  member_id uuid not null references public.loyalty_members (id),
  points integer not null check (points > 0),
  lots jsonb not null,                -- [{id, n}] hangi puan partisinden kaç puan ayrıldı (geri bırakmak için)
  otp_id uuid references public.loyalty_otp (id),
  status text not null default 'aktif' check (status in ('aktif', 'kesinlesti', 'birakildi')),
  created_at timestamptz not null default now(),
  closed_at timestamptz
);
create unique index if not exists site_point_holds_one on public.site_point_holds (order_id) where status = 'aktif';

alter table public.site_accounts enable row level security;
alter table public.site_sessions enable row level security;
alter table public.site_point_holds enable row level security;
revoke all on public.site_accounts, public.site_sessions, public.site_point_holds from anon, authenticated;
grant select on public.site_accounts, public.site_point_holds to authenticated;
create policy site_accounts_sel on public.site_accounts for select to authenticated using (is_active_user());
create policy site_point_holds_sel on public.site_point_holds for select to authenticated using (is_active_user());

-- ---------- yardımcılar ----------
create or replace function public._site_iph(p_ip text)
returns text language sql immutable as $$ select case when nullif(p_ip, '') is null then null else _ly_hash('ip:' || p_ip) end $$;

-- "Web Sitesi" personeli adına çalış / geri dön (köprüyle aynı yöntem)
create or replace function public._site_as_web()
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_staff uuid := nullif(_site_setting('web_staff_id') #>> '{}', '')::uuid; v_prev jsonb;
begin
  if v_staff is null or not exists (select 1 from profiles where id = v_staff and active) then
    raise exception 'Web Sitesi personeli tanımlı değil ya da pasif (site ayarı: web_staff_id)'; end if;
  v_prev := jsonb_build_object('c', current_setting('request.jwt.claims', true), 's', current_setting('request.jwt.claim.sub', true), 'staff', v_staff);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_staff, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  perform set_config('request.jwt.claim.sub', v_staff::text, true);
  return v_prev;
end $$;

create or replace function public._site_unas(p_prev jsonb)
returns void language plpgsql security definer set search_path to 'public'
as $$
begin
  perform set_config('request.jwt.claims', coalesce(p_prev ->> 'c', ''), true);
  perform set_config('request.jwt.claim.sub', coalesce(p_prev ->> 's', ''), true);
end $$;

-- Sitenin SMS kodunu doğrulama adımında kullanılan, mağazanın beklediği biçimde "doğrulanmış" kayıt.
-- Müşteri kodu sitede gerçekten doğruladı; bu kayıt o doğrulamanın CepOS'taki karşılığıdır (kaynağı provider_id'de).
create or replace function public._site_otp_proxy(p_phone text, p_purpose text, p_staff uuid, p_src uuid, p_member uuid)
returns uuid language plpgsql security definer set search_path to 'public'
as $$
declare v uuid := gen_random_uuid();
begin
  insert into loyalty_otp (id, phone, purpose, member_id, code_hash, expires_at, status, created_by, verified_at, verified_by, provider_id)
  values (v, p_phone, p_purpose, p_member, '-', now() + interval '5 minutes', 'dogrulandi', p_staff, now(), p_staff, 'site:' || coalesce(p_src::text, '-'));
  return v;
end $$;

-- Oturum anahtarından site hesabı
create or replace function public._site_account(p_token text)
returns uuid language plpgsql security definer set search_path to 'public'
as $$
declare s site_sessions;
begin
  if coalesce(length(p_token), 0) < 32 then raise exception 'OTURUM: Giriş yapın'; end if;
  select * into s from site_sessions where token_hash = _ly_hash('tok:' || p_token);
  if s.id is null or s.revoked_at is not null or s.expires_at < now() then raise exception 'OTURUM: Oturum süresi doldu, yeniden giriş yapın'; end if;
  if not exists (select 1 from site_accounts where id = s.account_id and status = 'aktif') then raise exception 'OTURUM: Hesap bulunamadı'; end if;
  if s.last_at < now() - interval '5 minutes' then update site_sessions set last_at = now() where id = s.id; end if;
  return s.account_id;
end $$;

-- Oturum aç: site oturumu + (sadakat üyesiyse ve portal açıksa) aynı anahtarla portal oturumu,
-- böylece Hesabım'da mevcut portal işlemleri (puan, fişler, izinler) aynen kullanılır.
create or replace function public._site_session(p_account uuid, p_ip text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; v_tok text := _ly_tok(); v_exp timestamptz := now() + interval '90 days'; r jsonb := _ly_rules();
begin
  select * into a from site_accounts where id = p_account;
  insert into site_sessions (account_id, token_hash, expires_at, ip_hash) values (a.id, _ly_hash('tok:' || v_tok), v_exp, _site_iph(p_ip));
  if a.member_id is not null and coalesce((r ->> 'portal_on')::boolean, true) and _ly_on() then
    insert into loyalty_portal_sessions (member_id, token_hash, expires_at, ip_hash) values (a.member_id, _ly_hash('tok:' || v_tok), v_exp, _site_iph(p_ip));
  end if;
  update site_accounts set last_login_at = now() where id = a.id;
  return jsonb_build_object('ok', true, 'token', v_tok, 'expires_at', v_exp, 'member', a.member_id is not null);
end $$;

-- ---------- SMS kodu ----------
-- p: {phone, purpose: 'site' | 'site_puan', ip, token (site_puan için)}
create or replace function public.site_otp_issue(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare r jsonb := _ly_rules(); v_pur text := p ->> 'purpose'; v_phone text; v_iph text := _site_iph(p ->> 'ip');
        v_acc site_accounts; v_m loyalty_members; v_id uuid := gen_random_uuid(); v_code text; v_ttl int; v_last timestamptz;
begin
  if v_pur is null or v_pur not in ('site', 'site_puan') then raise exception 'Geçersiz kod amacı'; end if;
  if v_pur = 'site' then
    v_phone := _ly_phone(p ->> 'phone');
    if v_phone is null then raise exception 'Geçerli bir cep telefonu yazın (05XX XXX XX XX)'; end if;
  else
    select * into v_acc from site_accounts where id = _site_account(p ->> 'token');
    select * into v_m from loyalty_members where id = v_acc.member_id;
    if v_m.id is null or v_m.status <> 'aktif' then raise exception 'Puan kullanmak için aktif sadakat üyeliği gerekir'; end if;
    if not _ly_on() then raise exception 'Sadakat programı şu an kapalı'; end if;
    v_phone := v_m.phone;
  end if;
  -- bağlantı (IP) başına sınır
  if v_iph is not null and (select count(*) from loyalty_otp where ip_hash = v_iph and purpose in ('site', 'site_puan') and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'Bu bağlantıdan çok fazla deneme yapıldı. Bir saat sonra tekrar deneyin.'; end if;
  -- numara başına sınır (mağazadaki kodlarla ortak sayılır)
  select max(created_at) into v_last from loyalty_otp where phone = v_phone and purpose not in ('kasa', 'yetkili') and coalesce(provider_id, '') not like 'site:%';
  if v_last > now() - interval '60 seconds' then raise exception 'Yeni kod için 1 dakika bekleyin'; end if;
  if (select count(*) from loyalty_otp where phone = v_phone and purpose not in ('kasa', 'yetkili') and coalesce(provider_id, '') not like 'site:%' and created_at > now() - interval '10 minutes') >= 3 then
    raise exception 'Bu numaraya çok sık kod istendi. 10 dakika sonra tekrar deneyin.'; end if;
  if (select count(*) from loyalty_otp where phone = v_phone and purpose not in ('kasa', 'yetkili') and coalesce(provider_id, '') not like 'site:%' and created_at > now() - interval '24 hours') >= 10 then
    raise exception 'Bu numaraya bugün çok fazla kod istendi. Yarın tekrar deneyin.'; end if;
  update loyalty_otp set status = 'iptal' where phone = v_phone and purpose = v_pur and status in ('olusturuldu', 'gonderildi');
  v_ttl := greatest(1, least(30, coalesce(_ly_n(r, 'otp_ttl'), 5)))::int;
  v_code := _ly_code();
  insert into loyalty_otp (id, phone, purpose, member_id, code_hash, expires_at, ip_hash)
  values (v_id, v_phone, v_pur, v_m.id, _ly_hash(v_id::text || ':' || v_code), now() + make_interval(mins => v_ttl), v_iph);
  return jsonb_build_object('id', v_id, 'code', v_code, 'phone', v_phone, 'to', _ly_mask(v_phone), 'ttl', v_ttl, 'expires_at', now() + make_interval(mins => v_ttl));
end $$;

-- Kodu doğrular (en çok 5 deneme). Doğruysa kod kaydının kimliğini, değilse hata metnini döner.
create or replace function public._site_otp_check(p_phone text, p_purpose text, p_code text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_code text := regexp_replace(coalesce(p_code, ''), '\D', '', 'g'); o record; v_hit uuid; v_left int;
begin
  if length(v_code) <> 6 then return jsonb_build_object('ok', false, 'error', 'Kod 6 haneli olmalı'); end if;
  for o in select * from loyalty_otp where phone = p_phone and purpose = p_purpose and status in ('olusturuldu', 'gonderildi')
             and expires_at > now() and attempts < 5 order by created_at desc limit 3 for update loop
    if o.code_hash = _ly_hash(o.id::text || ':' || v_code) then v_hit := o.id; exit; end if;
  end loop;
  if v_hit is null then
    update loyalty_otp set attempts = attempts + 1 where phone = p_phone and purpose = p_purpose and status in ('olusturuldu', 'gonderildi') and expires_at > now() and attempts < 5;
    if not found then return jsonb_build_object('ok', false, 'error', 'Geçerli kod yok ya da süresi doldu. Yeni kod isteyin.'); end if;
    select max(5 - attempts) into v_left from loyalty_otp where phone = p_phone and purpose = p_purpose and status in ('olusturuldu', 'gonderildi') and expires_at > now();
    return jsonb_build_object('ok', false, 'error', case when coalesce(v_left, 0) <= 0 then 'Kod hatalı. Deneme hakkı bitti; yeni kod isteyin.' else 'Kod hatalı. Kalan deneme: ' || v_left end);
  end if;
  update loyalty_otp set status = 'dogrulandi', verified_at = now() where id = v_hit;
  return jsonb_build_object('ok', true, 'otp', v_hit);
end $$;

-- ---------- giriş / üyelik ----------
-- p: {phone, code, ip}. Hesap varsa oturum açar; yoksa üyelik formu için kısa ömürlü bilet döner.
create or replace function public.site_login(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_phone text := _ly_phone(p ->> 'phone'); v_chk jsonb; a site_accounts;
begin
  if v_phone is null then return jsonb_build_object('ok', false, 'error', 'Geçerli bir cep telefonu yazın'); end if;
  v_chk := _site_otp_check(v_phone, 'site', p ->> 'code');
  if not (v_chk ->> 'ok')::boolean then return v_chk; end if;
  select * into a from site_accounts where phone = v_phone;
  if a.id is not null and a.status = 'aktif' then
    update loyalty_otp set status = 'kullanildi', used_at = now() where id = (v_chk ->> 'otp')::uuid;
    -- mağazada sonradan sadakat üyesi olmuşsa bağla
    if a.member_id is null then
      update site_accounts set member_id = (select id from loyalty_members where phone = v_phone) where id = a.id;
    end if;
    return _site_session(a.id, p ->> 'ip');
  end if;
  if a.id is not null then return jsonb_build_object('ok', false, 'error', 'Bu hesap kapatılmış; mağazamızla iletişime geçin'); end if;
  return jsonb_build_object('ok', true, 'signup', true, 'ticket', v_chk ->> 'otp',
                            'loyalty_member', exists (select 1 from loyalty_members where phone = v_phone));
end $$;

-- p: {ticket, name, email, consents: {uyelik: true, sadakat: bool, iys: bool}, version, ip}
create or replace function public.site_signup(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare o loyalty_otp; v_c uuid; v_m uuid; v_acc uuid; v_prev jsonb; v_proxy uuid; c jsonb := coalesce(p -> 'consents', '{}');
        v_ly boolean := coalesce((c ->> 'sadakat')::boolean, false); v_iys boolean := coalesce((c ->> 'iys')::boolean, false); v_now timestamptz := now();
begin
  select * into o from loyalty_otp where id = nullif(p ->> 'ticket', '')::uuid for update;
  if o.id is null or o.purpose <> 'site' or o.status <> 'dogrulandi' or o.verified_at < now() - interval '15 minutes' then
    raise exception 'Doğrulama süresi doldu; telefonunuza yeni kod isteyin'; end if;
  if coalesce((c ->> 'uyelik')::boolean, false) is not true then raise exception 'Üyelik sözleşmesi ve KVKK aydınlatma metnini onaylayın'; end if;
  if exists (select 1 from site_accounts where phone = o.phone) then raise exception 'Bu numarayla zaten bir hesap var; giriş yapın'; end if;
  if nullif(trim(coalesce(p ->> 'email', '')), '') is not null and not _em_valid(lower(trim(p ->> 'email'))) then raise exception 'E-posta adresi geçersiz'; end if;
  v_c := web_contact_for('0' || o.phone, p ->> 'name', p ->> 'email');
  if exists (select 1 from site_accounts where contact_id = v_c) then raise exception 'Bu müşteri kaydıyla zaten bir hesap var'; end if;
  select id into v_m from loyalty_members where phone = o.phone;
  -- sadakat programına katılım: mağazanın üyelik fonksiyonuyla (kurallar ve bildirimler aynen)
  if v_ly and v_m is null then
    if not _ly_on() then raise exception 'Sadakat programı şu an kapalı; sadakat onayı olmadan üye olabilirsiniz'; end if;
    v_prev := _site_as_web();
    v_proxy := _site_otp_proxy(o.phone, 'kayit', (v_prev ->> 'staff')::uuid, o.id, null);
    v_m := loyalty_join(jsonb_build_object('contact_id', v_c, 'phone', o.phone, 'kvkk', true, 'otp', v_proxy,
                                           'email', p ->> 'email', 'marketing', v_iys));
    perform _site_unas(v_prev);
  end if;
  if v_iys then update contacts set marketing_ok = true, marketing_ok_at = coalesce(marketing_ok_at, v_now) where id = v_c; end if;
  insert into site_accounts (contact_id, phone, member_id, consents)
  values (v_c, o.phone, v_m, jsonb_build_object(
            'uyelik_kvkk', v_now, 'sadakat', case when v_ly then v_now end, 'iys', case when v_iys then v_now end,
            'version', left(coalesce(p ->> 'version', ''), 40), 'ip_hash', _site_iph(p ->> 'ip')))
  returning id into v_acc;
  update loyalty_otp set status = 'kullanildi', used_at = now(), member_id = v_m where id = o.id;
  return _site_session(v_acc, p ->> 'ip');
end $$;

create or replace function public.site_logout(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
begin
  update site_sessions set revoked_at = now() where token_hash = _ly_hash('tok:' || coalesce(p_token, '')) and revoked_at is null;
  update loyalty_portal_sessions set revoked_at = now() where token_hash = _ly_hash('tok:' || coalesce(p_token, '')) and revoked_at is null;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.site_account_info(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; c contacts; m loyalty_members;
begin
  select * into a from site_accounts where id = _site_account(p_token);
  select * into c from contacts where id = a.contact_id;
  select * into m from loyalty_members where id = a.member_id;
  return jsonb_build_object('name', c.name, 'phone', _ly_mask(a.phone), 'email', c.email, 'iys', c.marketing_ok,
    'consents', a.consents - 'ip_hash', 'member', m.id is not null, 'loyalty_on', _ly_on(),
    'points', case when m.id is not null then _ly_avail(m.id) end, 'points_pending', case when m.id is not null then _ly_pending(m.id) end);
end $$;

-- Hesabım'dan: sadakat programına katıl, ticari ileti iznini aç / kapat, e-posta ekle.  p: {sadakat: true, iys: bool, email}
create or replace function public.site_account_update(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; v_prev jsonb; v_proxy uuid; v_m uuid;
begin
  select * into a from site_accounts where id = _site_account(p_token) for update;
  if nullif(trim(coalesce(p ->> 'email', '')), '') is not null then
    if not _em_valid(lower(trim(p ->> 'email'))) then raise exception 'E-posta adresi geçersiz'; end if;
    update contacts set email = lower(trim(p ->> 'email')) where id = a.contact_id;
  end if;
  if p ? 'iys' and jsonb_typeof(p -> 'iys') = 'boolean' then
    if (p ->> 'iys')::boolean then
      update contacts set marketing_ok = true, marketing_ok_at = now() where id = a.contact_id and not marketing_ok;
    else
      update contacts set marketing_ok = false where id = a.contact_id;
      update ly_sms set status = 'iptal' where contact_id = a.contact_id and status in ('bekliyor', 'hata');
    end if;
    update site_accounts set consents = consents || jsonb_build_object('iys', case when (p ->> 'iys')::boolean then to_jsonb(now()) else 'null'::jsonb end) where id = a.id;
  end if;
  if coalesce((p ->> 'sadakat')::boolean, false) and a.member_id is null then
    select id into v_m from loyalty_members where phone = a.phone;
    if v_m is null then
      if not _ly_on() then raise exception 'Sadakat programı şu an kapalı'; end if;
      v_prev := _site_as_web();
      v_proxy := _site_otp_proxy(a.phone, 'kayit', (v_prev ->> 'staff')::uuid, null, null);
      v_m := loyalty_join(jsonb_build_object('contact_id', a.contact_id, 'phone', a.phone, 'kvkk', true, 'otp', v_proxy));
      perform _site_unas(v_prev);
    end if;
    update site_accounts set member_id = v_m, consents = consents || jsonb_build_object('sadakat', now()) where id = a.id;
  end if;
  return site_account_info(p_token);
end $$;

-- ---------- sitede puan kullanımı (yalnız site sunucusu) ----------
-- Ödemeye geçerken: SMS kodu doğrulanır, puan ayrılır, sipariş tutarı düşer.
create or replace function public.web_points_hold(p_order uuid, p_token text, p_code text, p_points integer)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; o web_orders; m loyalty_members; r jsonb := _ly_rules(); v_chk jsonb; v_avail int; v_pre numeric;
        l record; v_left int := p_points; v_t int; v_lots jsonb := '[]';
begin
  select * into a from site_accounts where id = _site_account(p_token);
  select * into o from web_orders where id = p_order for update;
  if o.id is null or o.contact_id is distinct from a.contact_id then raise exception 'Sipariş bulunamadı'; end if;
  if o.status <> 'odeme_bekliyor' or o.sale_id is not null then raise exception 'Sipariş ödeme beklemiyor'; end if;
  if exists (select 1 from site_point_holds where order_id = o.id and status = 'aktif') then raise exception 'Bu siparişte zaten puan ayrıldı'; end if;
  select * into m from loyalty_members where id = a.member_id for update;
  if m.id is null or m.status <> 'aktif' then raise exception 'Puan kullanmak için aktif sadakat üyeliği gerekir'; end if;
  if not _ly_on() then raise exception 'Sadakat programı şu an kapalı'; end if;
  if p_points is null or p_points <= 0 then raise exception 'Puan pozitif olmalı'; end if;
  if p_points < _ly_n(r, 'min_use') then raise exception 'En az % puan kullanılabilir', _ly_n(r, 'min_use'); end if;
  v_avail := _ly_avail(m.id);
  if p_points > v_avail then raise exception 'Kullanılabilir puan yetersiz (bakiye %)', v_avail; end if;
  v_pre := o.total;
  if p_points > floor(v_pre * _ly_n(r, 'max_use_pct') / 100) then
    raise exception 'Bir siparişte en çok %%% puanla ödenebilir (en çok % puan)', _ly_n(r, 'max_use_pct'), floor(v_pre * _ly_n(r, 'max_use_pct') / 100); end if;
  if exists (select 1 from web_order_lines where order_id = o.id and kind = 'paket') and not coalesce((_k_rules() ->> 'stack_points')::boolean, true) then
    raise exception 'Koruma paketi indirimi puanla birlikte kullanılamaz'; end if;
  v_chk := _site_otp_check(m.phone, 'site_puan', p_code);
  if not (v_chk ->> 'ok')::boolean then raise exception '%', v_chk ->> 'error'; end if;
  -- puanı ayır (en erken bitecek partiden başlayarak; mağazadaki harcama sırasıyla aynı)
  for l in select id, remaining from loyalty_ledger where member_id = m.id and remaining > 0 and avail_at <= now() and (expires_at is null or expires_at > now())
           order by expires_at nulls last, avail_at, created_at for update loop
    exit when v_left <= 0;
    v_t := least(l.remaining, v_left);
    update loyalty_ledger set remaining = remaining - v_t where id = l.id;
    v_lots := v_lots || jsonb_build_object('id', l.id, 'n', v_t);
    v_left := v_left - v_t;
  end loop;
  if v_left > 0 then raise exception 'Kullanılabilir puan yetersiz'; end if;
  insert into site_point_holds (order_id, member_id, points, lots, otp_id) values (o.id, m.id, p_points, v_lots, (v_chk ->> 'otp')::uuid);
  update loyalty_otp set status = 'kullanildi', used_at = now() where id = (v_chk ->> 'otp')::uuid;
  update web_orders set member_id = m.id, points_used = p_points, total = total - p_points, updated_at = now() where id = o.id;
  return jsonb_build_object('ok', true, 'points', p_points, 'total', o.total - p_points);
end $$;

-- Ayrılan puanı partilerine geri koyar.  p_close: 'birakildi' (iptal / süre) ya da 'kesinlesti' (satışa dönüyor)
create or replace function public._site_points_release(p_order uuid, p_close text)
returns integer language plpgsql security definer set search_path to 'public'
as $$
declare h site_point_holds; x jsonb;
begin
  select * into h from site_point_holds where order_id = p_order and status = 'aktif' for update;
  if h.id is null then return 0; end if;
  for x in select * from jsonb_array_elements(h.lots) loop
    update loyalty_ledger set remaining = remaining + (x ->> 'n')::int where id = (x ->> 'id')::uuid;
  end loop;
  update site_point_holds set status = p_close, closed_at = now() where id = h.id;
  if p_close = 'birakildi' then
    update web_orders set total = total + h.points, points_used = 0, updated_at = now() where id = p_order and sale_id is null;
  end if;
  return h.points;
end $$;

-- Stok bırakılırken puan da bırakılır (202'deki fonksiyon, puan eklenerek yeniden tanımlanır)
create or replace function public.web_hold_release(p_order uuid, p_reason text default 'iptal')
returns integer language plpgsql security definer set search_path to 'public'
as $$
declare h stock_holds; n int := 0;
begin
  for h in select * from stock_holds where order_id = p_order and status = 'aktif' for update loop
    if h.product_id is not null then
      update products set status = 'stokta' where id = h.product_id and status = 'rezerve';
    else
      perform acc_stock_change(h.accessory_id, h.qty);
    end if;
    update stock_holds set status = 'birakildi', released_at = now(), reason = left(p_reason, 200) where id = h.id;
    n := n + 1;
  end loop;
  perform _site_points_release(p_order, 'birakildi');
  return n;
end $$;

-- ---------- köprü: puan kullanımıyla (206'daki fonksiyon, puan eklenerek yeniden tanımlanır) ----------
create or replace function public._web_order_to_sale(p_order uuid, p_pay jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare
  o web_orders; l web_order_lines; c web_order_lines; k protection_packages; wp warranty_packages; h stock_holds; ph site_point_holds;
  v_method text := p_pay ->> 'method'; v_amount numeric := (p_pay ->> 'amount')::numeric;
  v_items jsonb := '[]'; v_accs jsonb := '[]'; v_bundles jsonb := '[]'; v_ws jsonb := '[]';
  v_net numeric := 0; v_tot numeric; v_exp numeric; v_left numeric; v_bn numeric; v_n int; v_i int;
  v_sale jsonb; v_ly jsonb; v_res jsonb; v_sale_id uuid; v_has_ly boolean; v_prev jsonb; v_staff uuid; v_proxy uuid;
  v_ship uuid; v_days int; v_av timestamptz; v_base numeric; v_pts numeric; v_x jsonb; v_arr jsonb; v_last int; v_cnt int;
begin
  select * into o from web_orders where id = p_order for update;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.sale_id is not null then raise exception 'Bu sipariş zaten satışa çevrildi'; end if;
  if o.status not in ('odeme_bekliyor', 'odendi') then raise exception 'Sipariş durumu uygun değil (%)', o.status; end if;
  if v_method is distinct from o.pay_method then raise exception 'Ödeme şekli siparişle uyuşmuyor'; end if;
  if v_amount is null or abs(v_amount - o.total) > 0.01 then raise exception 'Ödenen tutar (%) sipariş tutarına (%) eşit değil', v_amount, o.total; end if;
  if o.contact_id is null then raise exception 'Siparişte müşteri yok'; end if;
  if o.points_used > 0 then
    select * into ph from site_point_holds where order_id = o.id and status = 'aktif';
    if ph.id is null or ph.points <> o.points_used then raise exception 'Siparişteki puan ayırması bulunamadı'; end if;
    if o.member_id is null or not _ly_on() then raise exception 'Puan kullanılan siparişte sadakat programı kapalı ya da üye yok'; end if;
  end if;

  for h in select * from stock_holds where order_id = o.id and status = 'aktif' for update loop
    if h.product_id is not null then update products set status = 'stokta' where id = h.product_id and status = 'rezerve';
    else perform acc_stock_change(h.accessory_id, h.qty); end if;
    update stock_holds set status = 'satisa_dondu', released_at = now(), reason = 'satış' where id = h.id;
  end loop;

  for l in select * from web_order_lines where order_id = o.id and parent_id is null order by line_no loop
    if l.kind = 'cihaz' then
      v_items := v_items || jsonb_build_object('product_id', l.product_id, 'price', l.unit_price, 'discount', l.discount);
      v_net := v_net + l.unit_price - l.discount;
    elsif l.kind = 'aksesuar' then
      v_accs := v_accs || jsonb_build_object('accessory_id', l.accessory_id, 'qty', l.qty, 'price', l.unit_price, 'discount', l.discount);
      v_net := v_net + l.qty * l.unit_price - l.discount;
    elsif l.kind = 'garanti' then
      select * into wp from warranty_packages where id = l.warranty_package_id;
      if wp.id is null then raise exception 'Garanti paketi bulunamadı'; end if;
      v_accs := v_accs || jsonb_build_object('accessory_id', wp.service_id, 'qty', 1, 'price', l.unit_price, 'discount', l.discount);
      v_ws := v_ws || jsonb_build_object('package_id', wp.id, 'imei', l.meta ->> 'imei', 'imei2', l.meta ->> 'imei2', 'device', l.meta ->> 'device',
                                         'parts', coalesce(l.meta -> 'parts', '[]'), 'mats', coalesce(l.meta -> 'mats', '{}'));
      v_net := v_net + l.unit_price - l.discount;
    elsif l.kind = 'paket' then
      select * into k from protection_packages where id = l.package_id;
      if k.id is null then raise exception 'Koruma paketi bulunamadı'; end if;
      select coalesce(sum(qty * unit_price), 0), count(*) into v_tot, v_n from web_order_lines where parent_id = l.id;
      v_exp := _k_calc(k.disc_type, k.disc_value, v_tot); v_left := v_exp; v_i := 0;
      for c in select * from web_order_lines where parent_id = l.id order by line_no loop
        v_i := v_i + 1;
        v_bn := case when v_i = v_n then v_left else round(v_exp * (c.qty * c.unit_price) / nullif(v_tot, 0), 2) end;
        v_left := v_left - v_bn;
        v_accs := v_accs || jsonb_build_object('accessory_id', c.accessory_id, 'qty', c.qty, 'price', c.unit_price, 'discount', v_bn, 'bn', v_bn,
                                               'kb', jsonb_build_object('k', l.id::text, 'slot', c.meta ->> 'slot'));
        v_net := v_net + c.qty * c.unit_price - v_bn;
      end loop;
      v_bundles := v_bundles || jsonb_build_object('k', l.id::text, 'package_id', k.id);
    end if;
  end loop;

  -- Puan indirimi: ürün kalemlerine net tutar oranında dağıtılır (kargo hariç), kasadaki gibi kalem indirimi olur
  if o.points_used > 0 then
    v_base := v_net; v_left := o.points_used;
    v_cnt := jsonb_array_length(v_items) + jsonb_array_length(v_accs);
    v_i := 0;
    v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_items) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left else round(o.points_used * ((v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_items := v_arr; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_accs) loop
      v_i := v_i + 1;
      v_pts := case when v_i = v_cnt then v_left
                    else round(o.points_used * ((v_x ->> 'qty')::int * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
      v_left := v_left - v_pts;
      v_arr := v_arr || (v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts));
    end loop;
    v_accs := v_arr;
    v_net := v_net - o.points_used;
  end if;

  if o.shipping_fee > 0 then
    v_ship := nullif(_site_setting('kargo_hizmet_id') #>> '{}', '')::uuid;
    if v_ship is null or not exists (select 1 from accessories where id = v_ship and is_service and active) then
      raise exception 'Kargo ücreti için hizmet ürünü tanımlı değil (site ayarı: kargo_hizmet_id)'; end if;
    v_accs := v_accs || jsonb_build_object('accessory_id', v_ship, 'qty', 1, 'price', o.shipping_fee, 'discount', 0);
    v_net := v_net + o.shipping_fee;
  end if;

  if abs(v_net - o.total) > 0.01 then raise exception 'Sipariş tutarı (%) kalemlerle (%) uyuşmuyor; fiyat ya da paket değişmiş olabilir', o.total, v_net; end if;

  v_prev := _site_as_web(); v_staff := (v_prev ->> 'staff')::uuid;
  v_sale := jsonb_build_object('customer', o.contact_id, 'items', v_items, 'accessories', v_accs, 'trade_ins', '[]'::jsonb,
    'payments', jsonb_build_array(jsonb_build_object('method', 'havale', 'amount', o.total)),
    'note', 'Web sitesi · ' || o.order_no, 'staff', v_staff, 'sold_at', now());

  if not has_perm('make_sale') then raise exception 'Web Sitesi personelinin satış yetkisi yok (make_sale)'; end if;
  if jsonb_array_length(v_ws) > 0 and not has_perm('warranty_use') then raise exception 'Web Sitesi personelinin garanti satma yetkisi yok (warranty_use)'; end if;
  v_has_ly := o.member_id is not null and _ly_on();
  if v_has_ly then
    v_ly := jsonb_build_object('member', o.member_id, 'use_points', o.points_used, 'sale', v_sale);
    if o.points_used > 0 then
      -- ayrılan puanı geri koy; loyalty_sale kendi kurallarıyla yeniden harcar (müşterinin SMS doğrulaması sitede yapıldı)
      perform _site_points_release(o.id, 'kesinlesti');
      v_proxy := _site_otp_proxy((select phone from loyalty_members where id = o.member_id), 'kullanim', v_staff, ph.otp_id, o.member_id);
      v_ly := v_ly || jsonb_build_object('otp', v_proxy);
    end if;
  end if;

  if jsonb_array_length(v_bundles) > 0 then
    v_res := protection_sale(jsonb_build_object('bundles', v_bundles,
      'via', case when jsonb_array_length(v_ws) > 0 then 'warranty' when v_has_ly then 'loyalty' else 'complete' end,
      'payload', case when jsonb_array_length(v_ws) > 0 then
                        case when v_has_ly then jsonb_build_object('warranties', v_ws, 'loyalty', v_ly) else jsonb_build_object('warranties', v_ws, 'sale', v_sale) end
                      when v_has_ly then v_ly else v_sale end));
  elsif jsonb_array_length(v_ws) > 0 then
    v_res := warranty_sale(case when v_has_ly then jsonb_build_object('warranties', v_ws, 'loyalty', v_ly) else jsonb_build_object('warranties', v_ws, 'sale', v_sale) end);
  elsif v_has_ly then
    v_res := loyalty_sale(v_ly);
  else
    v_res := complete_sale(o.contact_id, v_items, '[]'::jsonb, v_sale -> 'payments', v_sale ->> 'note', v_staff, now(), v_accs);
  end if;

  perform _site_unas(v_prev);
  v_sale_id := (v_res ->> 'id')::uuid;

  update sales set channel = 'site', web_order_id = o.id where id = v_sale_id;
  if o.pay_method = 'kart' then
    update sale_payments set method = 'paytr' where sale_id = v_sale_id;
    update cash_entries set account = 'paytr', note = note || ' · PayTR' where ref_table = 'sales' and ref_id = v_sale_id and type = 'satis';
  end if;

  if v_has_ly then
    v_days := 14 + coalesce(nullif(_site_setting('puan_kargo_payi_gun') #>> '{}', '')::int, 0);
    v_av := now() + make_interval(days => v_days);
    update loyalty_ledger set expires_at = case when expires_at is null then null else expires_at + (greatest(avail_at, v_av) - avail_at) end,
                              avail_at = greatest(avail_at, v_av)
     where sale_id = v_sale_id and kind in ('kazan', 'hosgeldin');
    update loyalty_rewards set avail_at = greatest(avail_at, v_av) where earned_sale = v_sale_id;
  end if;

  update web_orders set status = 'odendi', paid_at = coalesce(paid_at, now()), sale_id = v_sale_id,
                        paytr_oid = coalesce(paytr_oid, nullif(p_pay ->> 'paytr_oid', '')), updated_at = now()
   where id = o.id;
  insert into web_order_events (order_id, status_from, status_to, note, actor)
  values (o.id, o.status, 'odendi', 'Satışa çevrildi · ' || (v_res ->> 'sale_no'), coalesce(nullif(p_pay ->> 'actor', ''), 'site'));
  return jsonb_build_object('ok', true, 'sale_id', v_sale_id, 'sale_no', v_res ->> 'sale_no', 'total', (v_res ->> 'total')::numeric);
end $$;

-- Ödeme onaylandı ama satışa çevrilemedi: ayrılan puan da bırakılmaz (para alındı; personel elle çözer).
-- web_order_paid (206) aynen geçerli.

-- ---------- yetkiler: hepsi yalnız sunucu (service role); tarayıcı doğrudan çağıramaz ----------
do $$
declare f text;
begin
  foreach f in array array[
    'public._site_iph(text)', 'public._site_as_web()', 'public._site_unas(jsonb)', 'public._site_otp_proxy(text, text, uuid, uuid, uuid)',
    'public._site_account(text)', 'public._site_session(uuid, text)', 'public._site_otp_check(text, text, text)', 'public._site_points_release(uuid, text)',
    'public.site_otp_issue(jsonb)', 'public.site_login(jsonb)', 'public.site_signup(jsonb)', 'public.site_logout(text)',
    'public.site_account_info(text)', 'public.site_account_update(text, jsonb)', 'public.web_points_hold(uuid, text, text, integer)',
    'public.web_hold_release(uuid, text)', 'public._web_order_to_sale(uuid, jsonb)']
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['public.site_otp_issue(jsonb)', 'public.site_login(jsonb)', 'public.site_signup(jsonb)', 'public.site_logout(text)',
    'public.site_account_info(text)', 'public.site_account_update(text, jsonb)', 'public.web_points_hold(uuid, text, text, integer)', 'public.web_hold_release(uuid, text)']
  loop
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;

insert into public.schema_migrations (num, file) values (208, '208_site_uyelik_puan.sql') on conflict (num) do nothing;
