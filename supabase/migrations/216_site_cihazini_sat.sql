-- 216 · Sitede Cihazını Sat
-- Yalnız ekleme: değerleme taleplerine dört yeni alan, sitenin okuyacağı bilgi ve sitenin açacağı talep işlemi.
-- Mevcut değerleme işlemleri (katalog formu, trade_quote_*) ve CepOS ekranları aynen çalışır.
--
-- Site ayarları (CepOS › Web Sitesi › Ayarlar › Cihazını Sat):
--   takas_bonus  : sayı (yüzde). Boş ya da 0 ise takas seçeneği bonussuz gösterilir.
--   cihaz_kargo  : {"on": true/false, "talimat": "müşteriye gösterilecek kargo talimatı"}

alter table public.trade_requests add column if not exists channel text;
alter table public.trade_requests add column if not exists delivery text;
alter table public.trade_requests add column if not exists payout text;
alter table public.trade_requests add column if not exists bonus_pct numeric;
do $$ begin
  alter table public.trade_requests add constraint trade_requests_delivery_check check (delivery is null or delivery in ('magaza', 'kargo'));
  alter table public.trade_requests add constraint trade_requests_payout_check check (payout is null or payout in ('nakit', 'takas'));
  alter table public.trade_requests add constraint trade_requests_bonus_check check (bonus_pct is null or (bonus_pct >= 0 and bonus_pct <= 50));
exception when duplicate_object then null; end $$;
comment on column public.trade_requests.channel is 'Talebin geldiği yer: null = katalog formu, site = web sitesi';
comment on column public.trade_requests.delivery is 'Siteden: magaza (randevuyla getirecek) ya da kargo (ücretsiz kargoyla gönderecek)';
comment on column public.trade_requests.payout is 'Siteden: nakit (nakit / IBAN) ya da takas (alışverişte kullanacak)';
comment on column public.trade_requests.bonus_pct is 'Takas seçildiyse talep anındaki takas bonusu (yüzde)';

-- Site ayarındaki takas bonusu (0–50 arası; geçersizse 0)
create or replace function public._site_takas_bonus()
returns numeric language plpgsql stable security definer set search_path to 'public'
as $$
declare v numeric;
begin
  begin v := (_site_setting('takas_bonus') #>> '{}')::numeric; exception when others then v := null; end;
  return case when v > 0 and v <= 50 then round(v, 1) else 0 end;
end $$;
revoke all on function public._site_takas_bonus() from public, anon, authenticated;

-- Sitenin Cihazını Sat sayfası için: mevcut değerleme bilgisi + kargo ve takas ayarları
create or replace function public.site_trade_info()
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare i jsonb := trade_quote_info(); k jsonb := coalesce(_site_setting('cihaz_kargo'), '{}'::jsonb);
begin
  return i || jsonb_build_object(
    'kargo_on', coalesce((k ->> 'on')::boolean, false) and nullif(btrim(coalesce(k ->> 'talimat', '')), '') is not null,
    'takas_bonus', _site_takas_bonus());
end $$;
revoke all on function public.site_trade_info() from public, anon, authenticated;
grant execute on function public.site_trade_info() to service_role;

-- Siteden değerleme talebi. Kurallar katalog formuyla aynı (trade_quote_create); farkları:
--   delivery = 'kargo' ise randevu sorulmaz (ayarda kargo açık olmalı), payout ve takas bonusu kaydedilir,
--   ip site sunucusundan gelir (p.ip), talep 'site' kanalıyla işaretlenir.
create or replace function public.site_trade_create(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare r jsonb := _tq_rules(); v_ph text := _ctl_phone(p ->> 'phone'); v_name text := left(regexp_replace(trim(coalesce(p ->> 'name', '')), '\s+', ' ', 'g'), 80);
  v_mail text := nullif(lower(trim(coalesce(p ->> 'email', ''))), ''); v_mk boolean := coalesce((p ->> 'marketing')::boolean, false);
  a jsonb; v_cat text := nullif(btrim(coalesce(p ->> 'cat', '')), ''); v_model text; v_gb int; v_in boolean; v_est jsonb; v_day date; v_slot text;
  v_ip text; v_c uuid; t trade_requests; d0 date := local_date(now());
  v_del text := case when p ->> 'delivery' = 'kargo' then 'kargo' else 'magaza' end;
  v_pay text := case when p ->> 'payout' = 'takas' then 'takas' else 'nakit' end;
  v_bonus numeric; k jsonb := coalesce(_site_setting('cihaz_kargo'), '{}'::jsonb);
begin
  if not coalesce((r ->> 'on')::boolean, false) then raise exception 'Online değerleme şu anda kapalı'; end if;
  if char_length(v_name) < 3 or v_name !~ '[[:alpha:]]' then raise exception 'Adını ve soyadını yaz'; end if;
  if v_ph is null then raise exception 'Cep telefonunu 05XX XXX XX XX biçiminde yaz'; end if;
  if v_mail is not null and v_mail !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'E-posta adresi geçersiz'; end if;
  if not coalesce((p ->> 'kvkk')::boolean, false) then raise exception 'Devam etmek için onay kutusunu işaretle'; end if;
  a := _tq_answers(coalesce(p -> 'answers', '{}'::jsonb));
  begin v_gb := nullif(p ->> 'gb', '')::int; exception when others then raise exception 'Hafızayı seç'; end;
  v_model := left(btrim(coalesce(p ->> 'model', '')), 80);
  v_in := exists (select 1 from price_refs where cat = v_cat and model = v_model) and coalesce((_pr_base(v_cat, _price_key(v_model), v_gb) ->> 'base')::numeric, 0) > 0;
  if not v_in then raise exception 'Bu cihaz için şu an online teklif veremiyoruz; mağazamızı arayabilirsin'; end if;
  v_bonus := case when v_pay = 'takas' then _site_takas_bonus() else null end;
  if v_del = 'kargo' then
    if not (coalesce((k ->> 'on')::boolean, false) and nullif(btrim(coalesce(k ->> 'talimat', '')), '') is not null) then
      raise exception 'Kargo ile gönderim şu an kapalı; mağazaya getirmeyi seç'; end if;
  else
    begin v_day := (p ->> 'visit_date')::date; exception when others then raise exception 'Mağazaya geleceğin günü seç'; end;
    if v_day is null or v_day < d0 or v_day > d0 + (r ->> 'days_ahead')::int then raise exception 'Mağazaya geleceğin günü seç'; end if;
    if (r -> 'closed_days') @> to_jsonb(extract(isodow from v_day)::int) then raise exception 'Mağazamız seçtiğin gün kapalı'; end if;
    v_slot := btrim(coalesce(p ->> 'visit_slot', ''));
    if not ((r -> 'slots') @> to_jsonb(v_slot)) then raise exception 'Saat aralığını seç'; end if;
  end if;
  -- aynı numaradan aynı cihaz için açık talep varsa yenisi açılmaz, mevcut talep güncellenir
  select * into t from trade_requests where phone = v_ph and lower(model) = lower(v_model) and gb is not distinct from v_gb and status in ('yeni', 'iletisim')
   order by created_at desc limit 1;
  if found then
    update trade_requests set visit_date = v_day, visit_slot = v_slot, delivery = v_del, payout = v_pay, bonus_pct = v_bonus, channel = 'site', updated_at = now(),
      history = history || jsonb_build_array(jsonb_build_object('at', now(), 'k', 'randevu', 'n',
        case when v_del = 'kargo' then 'Müşteri siteden kargo ile göndermeyi seçti'
             else 'Müşteri randevuyu siteden yeniledi: ' || to_char(v_day, 'DD.MM.YYYY') || ' ' || v_slot end))
     where id = t.id returning * into t;
    return jsonb_build_object('no', t.req_no, 'again', true, 'low', t.est_low, 'high', t.est_high, 'visit_date', v_day, 'visit_slot', v_slot,
      'model', t.model, 'gb', t.gb, 'delivery', v_del, 'payout', v_pay, 'bonus_pct', v_bonus,
      'kargo_talimat', case when v_del = 'kargo' then k ->> 'talimat' end);
  end if;
  -- kötüye kullanım sınırları (katalog formuyla aynı)
  v_ip := nullif(left(btrim(coalesce(p ->> 'ip', '')), 64), '');
  v_ip := case when v_ip is not null then encode(sha256(convert_to('tq:' || v_ip, 'UTF8')), 'hex') end;
  if (select count(*) from trade_requests where phone = v_ph and created_at > now() - interval '1 day') >= 3 then
    raise exception 'Bu numarayla bugün çok sayıda talep gönderildi. Lütfen bizi ara.'; end if;
  if v_ip is not null and (select count(*) from trade_requests where ip_hash = v_ip and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Çok sayıda istek gönderildi. Biraz sonra tekrar dene.'; end if;
  if (select count(*) from trade_requests where created_at > now() - interval '1 day') >= 100 then
    raise exception 'Talep şu anda alınamıyor. Lütfen bizi ara.'; end if;
  v_est := _tq_calc(v_cat, v_model, v_gb, a);
  select id into v_c from contacts where kind = 'musteri' and kvkk_at is null and right(regexp_replace(coalesce(phone, ''), '\D', '', 'g'), 10) = v_ph order by created_at limit 1;
  if v_c is null then
    insert into contacts (kind, name, phone, email, customer_type, acq_channel, acq_source, marketing_ok, marketing_ok_at)
    values ('musteri', v_name, '0' || v_ph, v_mail, 'bireysel', 'internet', 'web', v_mk, case when v_mk then now() end)
    returning id into v_c;
  else
    update contacts set email = coalesce(email, v_mail),
                        marketing_ok = marketing_ok or v_mk, marketing_ok_at = case when v_mk and not marketing_ok then now() else marketing_ok_at end
     where id = v_c;
  end if;
  insert into trade_requests (contact_id, name, phone, email, pref, cat, model, gb, in_list, answers, est_low, est_high, base_price, visit_date, visit_slot, note,
                              marketing_ok, ip_hash, history, channel, delivery, payout, bonus_pct)
  values (v_c, v_name, v_ph, v_mail, 'arama', v_cat, v_model, v_gb, true, a,
          (v_est ->> 'low')::numeric, (v_est ->> 'high')::numeric, (v_est ->> 'base')::numeric, v_day, v_slot,
          nullif(left(btrim(coalesce(p ->> 'note', '')), 500), ''), v_mk, v_ip,
          jsonb_build_array(jsonb_build_object('at', now(), 'k', 'olustu', 'n', 'Web sitesinden değerleme talebi'
            || case when v_del = 'kargo' then ' · kargo ile gönderecek' else '' end
            || case when v_pay = 'takas' then ' · takas' || case when v_bonus > 0 then ' (+%' || v_bonus || ')' else '' end else ' · nakit / IBAN' end)),
          'site', v_del, v_pay, v_bonus)
  returning * into t;
  begin
    if _n_on('degerleme_talep') then
      perform _notify_perm('view_trade_quotes', 'siparis', 'Siteden değerleme: ' || v_model || coalesce(' ' || v_gb || ' GB', ''),
        concat_ws(' · ', v_name, _ctl_phone_txt(v_ph), t.req_no,
                  case when t.est_high is not null then 'tahmini ' || _cl_tl(t.est_low) || ' – ' || _cl_tl(t.est_high) end,
                  case when v_del = 'kargo' then 'kargo ile gönderecek' else 'randevu ' || to_char(v_day, 'DD.MM') || ' ' || v_slot end,
                  case when v_pay = 'takas' then 'takas' else 'nakit / IBAN' end),
        'trade_requests', t.id, 'normal', null);
    end if;
  exception when others then raise warning 'değerleme bildirimi: %', sqlerrm; end;
  return jsonb_build_object('no', t.req_no, 'low', t.est_low, 'high', t.est_high, 'visit_date', v_day, 'visit_slot', v_slot,
    'model', v_model, 'gb', v_gb, 'delivery', v_del, 'payout', v_pay, 'bonus_pct', v_bonus,
    'kargo_talimat', case when v_del = 'kargo' then k ->> 'talimat' end);
end $$;
revoke all on function public.site_trade_create(jsonb) from public, anon, authenticated;
grant execute on function public.site_trade_create(jsonb) to service_role;

insert into public.app_settings (key, value) values ('site_cihaz_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (216, '216_site_cihazini_sat.sql') on conflict (num) do nothing;
