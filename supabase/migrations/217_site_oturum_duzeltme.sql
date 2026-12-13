-- 217 · Site oturum kontrolü düzeltmesi
-- Sorun: "select ... from site_accounts where id = _site_account(token)" biçiminde tablo boşken
-- _site_account hiç çağrılmıyor, geçersiz oturum hata yerine boş sonuç veriyordu (veri açığa çıkmıyordu).
-- Çözüm: oturum önce kontrol edilir, hesap sonra okunur. Davranış başka hiçbir yerde değişmez.
-- Yalnız site işlemlerini (208, 215) etkiler; CepOS'un mevcut fonksiyonlarına dokunmaz.

create or replace function public._site_hesap(p_token text, p_kilit boolean default false)
returns site_accounts language plpgsql security definer set search_path to 'public'
as $$
declare v_id uuid := _site_account(p_token); a site_accounts;
begin
  if p_kilit then select * into a from site_accounts where id = v_id for update;
  else select * into a from site_accounts where id = v_id; end if;
  return a;
end $$;
revoke all on function public._site_hesap(text, boolean) from public, anon, authenticated;

-- site_otp_issue: 208_site_uyelik_puan.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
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
    v_acc := _site_hesap(p ->> 'token');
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

-- site_account_info: 208_site_uyelik_puan.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
create or replace function public.site_account_info(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; c contacts; m loyalty_members;
begin
  a := _site_hesap(p_token);
  select * into c from contacts where id = a.contact_id;
  select * into m from loyalty_members where id = a.member_id;
  return jsonb_build_object('name', c.name, 'phone', _ly_mask(a.phone), 'email', c.email, 'iys', c.marketing_ok,
    'consents', a.consents - 'ip_hash', 'member', m.id is not null, 'loyalty_on', _ly_on(),
    'points', case when m.id is not null then _ly_avail(m.id) end, 'points_pending', case when m.id is not null then _ly_pending(m.id) end);
end $$;

-- site_account_update: 208_site_uyelik_puan.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
create or replace function public.site_account_update(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; v_prev jsonb; v_proxy uuid; v_m uuid;
begin
  a := _site_hesap(p_token, true);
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

-- web_points_hold: 208_site_uyelik_puan.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
create or replace function public.web_points_hold(p_order uuid, p_token text, p_code text, p_points integer)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; o web_orders; m loyalty_members; r jsonb := _ly_rules(); v_chk jsonb; v_avail int; v_pre numeric;
        l record; v_left int := p_points; v_t int; v_lots jsonb := '[]';
begin
  a := _site_hesap(p_token);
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

-- site_orders: 215_site_siparislerim.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
create or replace function public.site_orders(p_token text, p_limit integer default 20)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare a site_accounts;
begin
  a := _site_hesap(p_token);
  return coalesce((
    select jsonb_agg(x order by x ->> 'at' desc)
      from (
        select jsonb_build_object(
                 'id', o.id, 'no', o.order_no, 'at', o.created_at, 'status', o.status,
                 'pay', o.pay_method, 'delivery', o.delivery, 'total', o.total,
                 'items', (select string_agg(l.title || case when l.qty > 1 then ' × ' || l.qty else '' end, ', ' order by l.line_no)
                             from web_order_lines l where l.order_id = o.id and l.parent_id is null)) as x
          from web_orders o
         where o.contact_id = a.contact_id or _ly_phone(o.customer ->> 'phone') = a.phone
         order by o.created_at desc
         limit greatest(1, least(coalesce(p_limit, 20), 50))
      ) q), '[]'::jsonb);
end $$;

-- site_portal_session: 215_site_siparislerim.sql ile aynı; yalnız oturum satırı _site_hesap ile değişti
create or replace function public.site_portal_session(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; s site_sessions; r jsonb := _ly_rules();
begin
  a := _site_hesap(p_token);
  select * into s from site_sessions where token_hash = _ly_hash('tok:' || p_token);
  if a.member_id is null or not coalesce((r ->> 'portal_on')::boolean, true) or not _ly_on() then
    return jsonb_build_object('ok', false);
  end if;
  if not exists (select 1 from loyalty_portal_sessions where token_hash = s.token_hash and revoked_at is null and expires_at > now()) then
    insert into loyalty_portal_sessions (member_id, token_hash, expires_at, ip_hash)
      values (a.member_id, s.token_hash, s.expires_at, s.ip_hash)
      on conflict (token_hash) do update set member_id = excluded.member_id, expires_at = excluded.expires_at, revoked_at = null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

insert into public.schema_migrations (num, file) values (217, '217_site_oturum_duzeltme.sql') on conflict (num) do nothing;
