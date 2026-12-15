-- 222 · Takas Desteği Kampanyası (sahip kararı, 16.12.2026)
-- Cihazını Sat ile telefonunu bize satan her müşteriye otomatik indirim kuponu ve e-posta; kupon mağazada
-- (satış ekranı) ve sitede (ödeme sayfasındaki indirim kodu alanı) yalnız telefon alışverişinde, tek sefer kullanılır.
--
-- Kararlar: kupon tüm telefonlarda (sıfır, yenilenmiş, 2. el) geçer; tek kullanımlık; kodu bilen kullanabilir;
-- tutar kampanyadan okunur, verilmiş kuponun tutarı değişmez; sitede siparişte tek kod kuralı sürer (puanla birlikte
-- kullanılabilir); geçerlilik süresi kampanyada isteğe bağlıdır (boşsa süresiz). Kampanya kapatılınca yeni kupon
-- üretilmez, verilmiş kuponlar geçerli kalır.
--
-- Mevcut davranış değişmez: yeni tablo, yeni fonksiyonlar ve tetikleyiciler eklenir. İki kontrol kısıtı (kampanya
-- türü, e-posta türü) yalnız yeni türle genişletilir. Sitenin kendi sipariş fonksiyonları (web_order_create,
-- _web_order_to_sale; 213) canlıdaki hâlinden kopyalanıp yalnız takas kuponu satırları eklendi.

-- ---------------------------------------------------------------- kampanya ve kupon tablosu
alter table public.campaigns drop constraint campaigns_kind_check;
alter table public.campaigns add constraint campaigns_kind_check check (kind = any (array['sadakat', 'garanti', 'koruma', 'al3ode2', 'al1b1', 'hediye_ceki',
  'eski_model', 'ozel_indirim', 'takas_destegi']));

insert into public.campaigns (kind, name, active, rules, started_at)
values ('takas_destegi', 'Takas Desteği Kampanyası', true, '{"amount": 1000, "valid_days": null}', now())
on conflict (kind) do nothing;

create table if not exists public.trade_coupons (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  amount numeric(12,2) not null check (amount > 0),
  status text not null default 'aktif' check (status in ('aktif', 'ayrildi', 'kullanildi', 'iptal')),
  source text not null default 'otomatik' check (source in ('otomatik', 'elle')),
  contact_id uuid references public.contacts(id) on delete set null,
  name text, phone text, email text,
  trade_request_id uuid unique references public.trade_requests(id) on delete set null,
  expires_on date,
  sale_id uuid references public.sales(id) on delete set null,
  web_order_id uuid references public.web_orders(id) on delete set null,
  used_at timestamptz,
  note text check (note is null or char_length(note) <= 300),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  cancelled_at timestamptz, cancelled_by uuid references public.profiles(id) on delete set null, cancel_reason text
);
create index if not exists trade_coupons_status_idx on public.trade_coupons (status, created_at desc);
create index if not exists trade_coupons_sale_idx on public.trade_coupons (sale_id) where sale_id is not null;
create index if not exists trade_coupons_order_idx on public.trade_coupons (web_order_id) where web_order_id is not null;
-- Kuponlar yalnız fonksiyonlarla okunur ve yazılır (personel kod listesini doğrudan çekemez)
alter table public.trade_coupons enable row level security;

alter table public.web_orders add column if not exists trade_coupon_id uuid references public.trade_coupons(id) on delete set null;

-- ---------------------------------------------------------------- yardımcılar
create or replace function public._tk_rules()
returns jsonb language sql stable security definer set search_path to 'public'
as $$
  select coalesce((select jsonb_build_object('on', c.active, 'name', c.name,
                     'amount', coalesce(nullif(c.rules ->> 'amount', '')::numeric, 0),
                     'valid_days', nullif(c.rules ->> 'valid_days', '')::int)
                   from campaigns c where c.kind = 'takas_destegi'), '{"on": false, "amount": 0}'::jsonb)
$$;

-- Kodu yazım farklarından arındırır: "takas 7k4p2m", "TAKAS-7K4P2M", "7K4P2M" → "TAKAS-7K4P2M"
create or replace function public._tk_norm(p text)
returns text language sql immutable
as $$
  select case when x ~ '^(TAKAS)?[A-Z0-9]{6}$' then 'TAKAS-' || right(x, 6) end
    from (select regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g') x) s
$$;

create or replace function public._tk_is(p text)
returns boolean language sql immutable
as $$ select upper(coalesce(p, '')) ~ '^\s*TAKAS[\s-]*[A-Z0-9]{6}\s*$' $$;

create or replace function public._tk_code()
returns text language plpgsql volatile security definer set search_path to 'public'
as $$
declare a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; b bytea; c text; i int;
begin
  loop
    b := uuid_send(gen_random_uuid()); c := 'TAKAS-';
    for i in 0 .. 5 loop c := c || substr(a, (get_byte(b, i) % 32) + 1, 1); end loop;
    exit when not exists (select 1 from trade_coupons where code = c);
  end loop;
  return c;
end $$;

-- Kupon kullanılabilir mi? Hata metni (Türkçe) ya da null
create or replace function public._tk_err(t public.trade_coupons)
returns text language sql stable
as $$
  select case
    when t.id is null then 'Takas Desteği kuponu bulunamadı. Kodu kontrol et.'
    when t.status = 'kullanildi' then 'Bu Takas Desteği kuponu kullanılmış.'
    when t.status = 'iptal' then 'Bu Takas Desteği kuponu iptal edilmiş.'
    when t.status = 'ayrildi' then 'Bu kupon sitede ödemesi beklenen bir siparişte kullanılıyor.'
    when t.expires_on is not null and t.expires_on < local_date(now()) then 'Bu kuponun süresi ' || to_char(t.expires_on, 'DD.MM.YYYY') || ' tarihinde doldu.'
  end
$$;

-- Kupon üretir; e-posta adresi varsa ve "Takas Desteği kuponu" e-postası açıksa kuyruğa alır
create or replace function public._tk_issue(p_contact uuid, p_name text, p_phone text, p_email text, p_req uuid, p_source text, p_note text, p_by uuid)
returns public.trade_coupons language plpgsql security definer set search_path to 'public'
as $$
declare r jsonb := _tk_rules(); t trade_coupons; v_amt numeric := round(coalesce((r ->> 'amount')::numeric, 0), 2); v_days int := (r ->> 'valid_days')::int;
        v_mail text := nullif(lower(btrim(coalesce(p_email, ''))), '');
begin
  if v_amt <= 0 then raise exception 'Takas Desteği kampanyasında indirim tutarı tanımlı değil'; end if;
  insert into trade_coupons (code, amount, source, contact_id, name, phone, email, trade_request_id, expires_on, note, created_by)
  values (_tk_code(), v_amt, p_source, p_contact, nullif(left(btrim(coalesce(p_name, '')), 120), ''), nullif(left(btrim(coalesce(p_phone, '')), 20), ''),
          case when _em_valid(v_mail) then v_mail end, p_req, case when v_days > 0 then local_date(now()) + v_days end,
          nullif(left(btrim(coalesce(p_note, '')), 300), ''), p_by)
  returning * into t;
  if t.email is not null and _em_on('takas_kupon') then
    perform _em_put('takas_kupon', t.contact_id, t.email, 'trade_coupons', t.id, 'takas_kupon:' || t.id,
      jsonb_build_object('ad', nullif(split_part(coalesce(t.name, ''), ' ', 1), ''), 'code', t.code, 'amount', t.amount, 'expires_on', t.expires_on));
  end if;
  return t;
end $$;

-- ---------------------------------------------------------------- otomatik kupon: Cihazını Sat talebi "Cihaz alındı" olunca
create or replace function public._tk_trade_trg()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
declare r jsonb := _tk_rules();
begin
  if not coalesce((r ->> 'on')::boolean, false) or coalesce((r ->> 'amount')::numeric, 0) <= 0 then return null; end if;
  if exists (select 1 from trade_coupons where trade_request_id = new.id) then return null; end if;
  perform _tk_issue(new.contact_id, new.name, new.phone, new.email, new.id, 'otomatik', null, new.handled_by);
  return null;
exception when others then raise warning 'Takas Desteği kuponu üretilemedi: %', sqlerrm; return null;
end $$;
drop trigger if exists trade_requests_takas_kupon on public.trade_requests;
create trigger trade_requests_takas_kupon after update of status on public.trade_requests
  for each row when (new.status = 'alindi' and old.status is distinct from 'alindi') execute function public._tk_trade_trg();

-- ---------------------------------------------------------------- yönetim (CepOS › Kampanyalar › Takas Desteği Kampanyası)
create or replace function public.takas_kampanya_kaydet(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_amt numeric; v_days int; v_on boolean;
begin
  if not is_owner() then raise exception 'Takas Desteği kampanyasını yalnız işletme sahibi değiştirir'; end if;
  begin v_amt := round(nullif(p ->> 'amount', '')::numeric, 2); exception when others then raise exception 'İndirim tutarı geçersiz'; end;
  if v_amt is null or v_amt < 1 or v_amt > 100000 then raise exception 'İndirim tutarı 1 ile 100.000 ₺ arasında olmalı'; end if;
  begin v_days := nullif(p ->> 'valid_days', '')::int; exception when others then raise exception 'Geçerlilik süresi geçersiz'; end;
  if v_days is not null and (v_days < 1 or v_days > 3650) then raise exception 'Geçerlilik süresi 1 ile 3650 gün arasında olmalı (süresiz için boş bırak)'; end if;
  v_on := coalesce((p ->> 'on')::boolean, true);
  update campaigns set active = v_on, rules = coalesce(rules, '{}'::jsonb) || jsonb_build_object('amount', v_amt, 'valid_days', v_days),
         started_at = case when v_on and started_at is null then now() else started_at end, updated_at = now(), updated_by = auth.uid()
   where kind = 'takas_destegi';
  if not found then raise exception 'Kampanya bulunamadı'; end if;
  return _tk_rules();
end $$;

create or replace function public.takas_kupon_liste(p_limit int default 300)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
begin
  if not (is_active_user() and (is_owner() or has_perm('view_trade_quotes'))) then raise exception 'Takas Desteği kuponlarını görme yetkiniz yok'; end if;
  return jsonb_build_object('rules', _tk_rules(),
    'counts', (select jsonb_build_object(
        'aktif', count(*) filter (where status = 'aktif' and (expires_on is null or expires_on >= local_date(now()))),
        'kullanildi', count(*) filter (where status = 'kullanildi'),
        'ayrildi', count(*) filter (where status = 'ayrildi'),
        'suresi_doldu', count(*) filter (where status = 'aktif' and expires_on < local_date(now())),
        'iptal', count(*) filter (where status = 'iptal'),
        'kullanilan_tutar', coalesce(sum(amount) filter (where status = 'kullanildi'), 0)) from trade_coupons),
    'items', coalesce((select jsonb_agg(x order by x.created_at desc) from (
        select t.id, t.code, t.amount, t.status, t.source, t.name, t.phone, t.email, t.expires_on, t.used_at, t.note, t.created_at, t.cancel_reason,
               t.trade_request_id, tr.req_no, t.sale_id, s.sale_no, t.web_order_id, w.order_no,
               (t.status = 'aktif' and t.expires_on < local_date(now())) as expired
          from trade_coupons t left join trade_requests tr on tr.id = t.trade_request_id left join sales s on s.id = t.sale_id
          left join web_orders w on w.id = t.web_order_id
         order by t.created_at desc limit greatest(1, least(coalesce(p_limit, 300), 2000))) x), '[]'::jsonb));
end $$;

create or replace function public.takas_kupon_olustur(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare t trade_coupons; v_c uuid := nullif(p ->> 'contact_id', '')::uuid; c contacts;
begin
  if not is_owner() then raise exception 'Elle kupon yalnız işletme sahibi üretir'; end if;
  if v_c is not null then select * into c from contacts where id = v_c; end if;
  if coalesce(nullif(btrim(coalesce(p ->> 'name', '')), ''), c.name) is null then raise exception 'Müşterinin adını yazın'; end if;
  if nullif(btrim(coalesce(p ->> 'email', '')), '') is not null and not _em_valid(lower(btrim(p ->> 'email'))) then raise exception 'E-posta adresi geçersiz'; end if;
  t := _tk_issue(c.id, coalesce(nullif(btrim(coalesce(p ->> 'name', '')), ''), c.name), coalesce(nullif(btrim(coalesce(p ->> 'phone', '')), ''), c.phone),
                 coalesce(nullif(btrim(coalesce(p ->> 'email', '')), ''), c.email), null, 'elle', p ->> 'note', auth.uid());
  return to_jsonb(t);
end $$;

create or replace function public.takas_kupon_iptal(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path to 'public'
as $$
begin
  if not is_owner() then raise exception 'Kuponu yalnız işletme sahibi iptal eder'; end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then raise exception 'İptal nedenini yazın'; end if;
  update trade_coupons set status = 'iptal', cancelled_at = now(), cancelled_by = auth.uid(), cancel_reason = left(btrim(p_reason), 200), updated_at = now()
   where id = p_id and status = 'aktif';
  if not found then raise exception 'Yalnız kullanılmamış kupon iptal edilebilir'; end if;
end $$;

-- Satış ekranı: kod sorgulama
create or replace function public.takas_kupon_bak(p_code text)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare t trade_coupons; e text;
begin
  if not (is_active_user() and has_perm('make_sale')) then raise exception 'Satış yapma yetkiniz yok'; end if;
  select * into t from trade_coupons where code = _tk_norm(p_code);
  e := _tk_err(t);
  if e is not null then return jsonb_build_object('ok', false, 'err', e); end if;
  return jsonb_build_object('ok', true, 'code', t.code, 'amount', t.amount, 'name', t.name, 'expires_on', t.expires_on);
end $$;

-- ---------------------------------------------------------------- mağazada kullanım: satışı saran fonksiyon
-- p = {code, product_id, via: complete|gift|m3|protection|warranty|loyalty, payload}. Ekran indirimi seçilen telefonun
-- satır indirimine ekler; burada kupon doğrulanır, satış yapılır ve kupon aynı işlemde "kullanıldı" olur.
create or replace function public.takas_sale(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare t trade_coupons; e text; v_via text := coalesce(p ->> 'via', 'complete'); v_pay jsonb := coalesce(p -> 'payload', '{}');
        v_pid uuid := nullif(p ->> 'product_id', '')::uuid; v_it jsonb; v_use numeric; v_res jsonb; v_old text; x jsonb; v_free boolean;
begin
  if not (is_active_user() and has_perm('make_sale')) then raise exception 'Satış yapma yetkiniz yok'; end if;
  select * into t from trade_coupons where code = _tk_norm(p ->> 'code') for update;
  e := _tk_err(t);
  if e is not null then raise exception '%', e; end if;
  if v_pid is null then raise exception 'Takas Desteği kuponu için fişteki telefonu seçin'; end if;
  v_it := jsonb_path_query_first(v_pay, 'strict $.**.items[*] ? (@.product_id == $p)', jsonb_build_object('p', v_pid::text));
  if v_it is null then raise exception 'Takas Desteği kuponu yalnız telefon satışında kullanılır; seçilen telefon fişte yok'; end if;
  v_use := least(t.amount, coalesce((v_it ->> 'price')::numeric, 0));
  if v_use <= 0 then raise exception 'Telefonun satış fiyatı sıfır; kupon uygulanamaz'; end if;
  if coalesce((v_it ->> 'discount')::numeric, 0) + 0.005 < v_use then raise exception 'Kupon indirimi telefon satırına işlenmemiş; fişi yenileyip tekrar deneyin'; end if;

  -- İndirim yetkisi olmayan personel kuponla birlikte başka elle indirim giremez (puan kullanımı hariç; onu sadakat akışı denetler)
  v_free := has_perm('give_discount') or jsonb_path_exists(v_pay, 'strict $.**.member');
  if not v_free then
    for x in select * from jsonb_path_query(v_pay, 'strict $.**.items[*]') loop
      if coalesce((x ->> 'discount')::numeric, 0) - (case when x ->> 'product_id' = v_pid::text then v_use else 0 end)
         > coalesce(nullif(x ->> 'oi', '')::numeric, 0) + 0.005 then raise exception 'İndirim verme yetkiniz yok'; end if;
    end loop;
    for x in select * from jsonb_path_query(v_pay, 'strict $.**.accessories[*]') loop
      if coalesce((x ->> 'discount')::numeric, 0) > coalesce(nullif(x ->> 'om', '')::numeric, 0) + coalesce(nullif(x ->> 'oi', '')::numeric, 0)
         + coalesce(nullif(x ->> 'bn', '')::numeric, 0) + coalesce(nullif(x ->> 'm3', '')::numeric, 0) + 0.005 then raise exception 'İndirim verme yetkiniz yok'; end if;
    end loop;
  end if;

  v_old := coalesce(current_setting('anka.bn_disc', true), '');
  perform set_config('anka.bn_disc', '1', true);   -- kupon indirimi satır indirimi olarak geçer (yetki yukarıda denetlendi)
  v_res := case v_via
    when 'gift' then gift_card_sale(v_pay)
    when 'm3' then m3_sale(v_pay)
    when 'protection' then protection_sale(v_pay)
    when 'warranty' then warranty_sale(v_pay)
    when 'loyalty' then loyalty_sale(v_pay)
    when 'complete' then complete_sale(nullif(v_pay ->> 'customer', '')::uuid, coalesce(v_pay -> 'items', '[]'), coalesce(v_pay -> 'trade_ins', '[]'), coalesce(v_pay -> 'payments', '[]'),
                                       nullif(v_pay ->> 'note', ''), nullif(v_pay ->> 'staff', '')::uuid, coalesce(nullif(v_pay ->> 'sold_at', '')::timestamptz, now()), coalesce(v_pay -> 'accessories', '[]'))
  end;
  perform set_config('anka.bn_disc', v_old, true);
  if v_res is null then raise exception 'Geçersiz satış türü'; end if;
  update trade_coupons set status = 'kullanildi', sale_id = (v_res ->> 'id')::uuid, used_at = now(), updated_at = now() where id = t.id;
  return v_res || jsonb_build_object('takas', jsonb_build_object('code', t.code, 'amount', v_use));
end $$;

-- Satış iptal edilince kupon yeniden kullanılabilir olur
create or replace function public._tk_sale_cancel_trg()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
begin
  update trade_coupons set status = 'aktif', sale_id = null, web_order_id = null, used_at = null, updated_at = now()
   where sale_id = new.id and status = 'kullanildi';
  return null;
end $$;
drop trigger if exists sales_takas_kupon on public.sales;
create trigger sales_takas_kupon after update of status on public.sales
  for each row when (new.status = 'iptal' and old.status is distinct from 'iptal') execute function public._tk_sale_cancel_trg();

-- ---------------------------------------------------------------- sitede kullanım
-- p_phone: sepetteki telefonların toplamı. Kupon yalnız telefon tutarına uygulanır.
create or replace function public._tk_quote(p_code text, p_phone numeric)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare t trade_coupons; e text;
begin
  select * into t from trade_coupons where code = _tk_norm(p_code);
  e := _tk_err(t);
  if e is not null then return jsonb_build_object('ok', false, 'err', e); end if;
  if coalesce(p_phone, 0) <= 0 then return jsonb_build_object('ok', false, 'err', 'Takas Desteği kuponu yalnız telefon alışverişinde geçer. Sepetine bir telefon ekle.'); end if;
  return jsonb_build_object('ok', true, 'id', t.id, 'code', t.code, 'kind', 'takas', 'amount', t.amount, 'discount', least(t.amount, round(p_phone, 2)));
end $$;

-- Sitenin ödeme sayfası: indirim kodu ya da Takas Desteği kuponu (yalnız site sunucusu)
create or replace function public.web_kod_quote(p_code text, p_total numeric, p_pkg numeric default 0, p_phone numeric default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
begin
  if _tk_is(p_code) then return _tk_quote(p_code, p_phone); end if;
  return web_coupon_quote(p_code, p_total, p_pkg);
end $$;

-- Site siparişi satışa çevrilince kupon kullanıldı olur; sipariş iptal olur (süre dolması dahil) ya da kupon ayrılmışken
-- iptal edilirse yeniden kullanılabilir.
create or replace function public._tk_order_trg()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
begin
  if new.sale_id is not null and old.sale_id is null then
    update trade_coupons set status = 'kullanildi', sale_id = new.sale_id, used_at = now(), updated_at = now()
     where id = new.trade_coupon_id and status = 'ayrildi';
  end if;
  if new.status = 'iptal' and old.status is distinct from 'iptal' then
    update trade_coupons set status = 'aktif', web_order_id = null, updated_at = now() where id = new.trade_coupon_id and status = 'ayrildi';
  end if;
  return null;
end $$;
drop trigger if exists web_orders_takas_kupon on public.web_orders;
create trigger web_orders_takas_kupon after update of status, sale_id on public.web_orders
  for each row when (new.trade_coupon_id is not null) execute function public._tk_order_trg();

-- Sitedeki Takas Desteği kutusu: tutar kampanyadan okunur (herkese açık; yalnız açık/kapalı ve tutar)
create or replace function public.takas_destegi_public()
returns jsonb language sql stable security definer set search_path to 'public'
as $$ select jsonb_build_object('on', coalesce((r ->> 'on')::boolean, false) and coalesce((r ->> 'amount')::numeric, 0) > 0, 'amount', coalesce((r ->> 'amount')::numeric, 0))
        from (select _tk_rules() r) s $$;

-- ---------------------------------------------------------------- e-posta türü: "Takas Desteği kuponu" (varsayılan açık)
alter table public.email_queue drop constraint email_queue_kind_check;
alter table public.email_queue add constraint email_queue_kind_check check (kind = any (array['hosgeldin', 'fis', 'puan_hazir', 'puan_sure', 'odul', 'dogumgunu',
  'servis_kabul', 'servis_hazir', 'garanti_bitis', 'rezervasyon', 'anket', 'yorum_istegi', 'cihaz_bulundu', 'yenileme', 'geri_kazan', 'fiyat_alarmi', 'fiyat_dustu',
  'teklif_hatirlat', 'degerleme', 'servis_teklif', 'servis_hatirlat', 'iade', 'hediye_ceki', 'sahip_ozet', 'deneme', 'takas_kupon']));

insert into public.app_settings (key, value) values ('email_rules', '{"kinds": {"takas_kupon": true}}')
on conflict (key) do update set value = (
  case when app_settings.value ~ '^\s*\{' then app_settings.value::jsonb else '{}'::jsonb end
  || jsonb_build_object('kinds', coalesce(case when app_settings.value ~ '^\s*\{' then app_settings.value::jsonb -> 'kinds' end, '{}'::jsonb) || '{"takas_kupon": true}'::jsonb))::text;

-- ---------------------------------------------------------------- sitenin sipariş fonksiyonları (canlıdaki hâl + takas kuponu)
CREATE OR REPLACE FUNCTION public.web_order_create(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_pay text := p ->> 'pay_method';
  v_del text := coalesce(nullif(p ->> 'delivery', ''), 'kargo');
  v_cust jsonb := coalesce(p -> 'customer', '{}');
  v_ship numeric := round(coalesce((p ->> 'shipping_fee')::numeric, 0), 2);
  v_code text := nullif(trim(coalesce(p ->> 'coupon_code', '')), '');
  v_ip text := nullif(p ->> 'ip_hash', '');
  v_min int; v_contact uuid; v_id uuid; v_no text; v_lid uuid; v_par uuid;
  v_refs jsonb := '{}'; l jsonb; v_n int := 0; v_top int := 0;
  v_sub numeric := 0; v_pkg numeric := 0; v_disc numeric := 0; v_total numeric; v_cc jsonb; v_hold jsonb;
  v_phone numeric := 0; v_tk boolean := false;  -- 222: Takas Desteği kuponu
begin
  if v_pay is null or v_pay not in ('havale', 'magaza') then raise exception 'Ödeme şekli geçersiz'; end if;
  if v_del not in ('kargo', 'magaza') then raise exception 'Teslimat şekli geçersiz'; end if;
  if v_pay = 'magaza' and v_del <> 'magaza' then raise exception 'Mağazada ödeme yalnız mağazadan teslimde seçilebilir'; end if;
  if v_del = 'magaza' then v_ship := 0; end if;
  if v_ship < 0 then raise exception 'Kargo ücreti geçersiz'; end if;
  if jsonb_typeof(p -> 'lines') <> 'array' or jsonb_array_length(p -> 'lines') = 0 then raise exception 'Sepet boş'; end if;
  if jsonb_array_length(p -> 'lines') > 120 then raise exception 'Sepette çok fazla satır var'; end if;

  -- Aynı yerden ya da aynı numarayla çok sayıda ödenmemiş sipariş (stok kilitleme kötüye kullanımı)
  if v_ip is not null and (select count(*) from web_orders where ip_hash = v_ip and status = 'odeme_bekliyor' and created_at > now() - interval '1 hour') >= 3 then
    raise exception 'Ödemesi bekleyen siparişlerin var. Önce onları tamamla ya da biraz sonra tekrar dene.'; end if;

  v_min := case v_pay
    when 'havale' then coalesce(nullif(_site_setting('havale_bekleme_dk') #>> '{}', '')::int, 60)
    else 60 * coalesce(nullif(_site_setting('magaza_bekleme_saat') #>> '{}', '')::int, 24) end;

  v_contact := web_contact_for(v_cust ->> 'phone', v_cust ->> 'name', nullif(v_cust ->> 'email', ''));
  if (select count(*) from web_orders w where w.contact_id = v_contact and w.status = 'odeme_bekliyor' and w.created_at > now() - interval '1 hour') >= 3 then
    raise exception 'Ödemesi bekleyen siparişlerin var. Önce onları tamamla ya da biraz sonra tekrar dene.'; end if;

  -- Tutar önce hesaplanır (bildirim siparişin eklendiği anda doğru tutarla düşsün)
  for l in select * from jsonb_array_elements(p -> 'lines') loop
    if nullif(l ->> 'parent_ref', '') is null then
      v_top := v_top + 1;
      v_sub := v_sub + coalesce((l ->> 'qty')::int, 1) * round((l ->> 'unit_price')::numeric, 2);
      if l ->> 'kind' = 'cihaz' then v_phone := v_phone + round((l ->> 'unit_price')::numeric, 2); end if;  -- 222
      if l ->> 'kind' = 'paket' then v_pkg := v_pkg + coalesce((l ->> 'qty')::int, 1) * round((l ->> 'unit_price')::numeric, 2); end if;
    end if;
  end loop;
  if v_top = 0 then raise exception 'Sepet boş'; end if;
  if v_code is not null then
    v_tk := _tk_is(v_code);  -- 222: Takas Desteği kuponu yalnız telefon tutarına uygulanır
    v_cc := case when v_tk then _tk_quote(v_code, v_phone) else web_coupon_quote(v_code, v_sub, v_pkg) end;
    if not (v_cc ->> 'ok')::boolean then raise exception '%', v_cc ->> 'err'; end if;
    v_disc := (v_cc ->> 'discount')::numeric;
  end if;
  v_total := v_sub - v_disc + v_ship;
  if p ? 'total' and abs(v_total - (p ->> 'total')::numeric) > 0.01 then
    raise exception 'Sepet tutarı değişti (% ₺). Sayfayı yenileyip tekrar dene.', replace(to_char(v_total, 'FM9999999990.00'), '.', ','); end if;

  insert into web_orders (pay_method, delivery, contact_id, customer, shipping, shipping_fee, consents, note, ip_hash,
                          subtotal, discount, total, coupon_id, coupon_code)
  values (v_pay, v_del, v_contact,
          jsonb_build_object('name', left(trim(v_cust ->> 'name'), 120), 'phone', left(trim(v_cust ->> 'phone'), 20), 'email', left(trim(coalesce(v_cust ->> 'email', '')), 160)),
          case when v_del = 'kargo' then coalesce(p -> 'shipping', '{}') else '{}'::jsonb end,
          v_ship, coalesce(p -> 'consents', '{}'), nullif(left(trim(coalesce(p ->> 'note', '')), 500), ''), v_ip,
          v_sub, v_disc, v_total, case when v_tk then null else (v_cc ->> 'id')::uuid end, v_cc ->> 'code')
  returning id, order_no into v_id, v_no;
  if v_tk then  -- 222: kupon siparişe ayrılır; sipariş iptal olursa ya da süresi dolarsa geri açılır
    update trade_coupons set status = 'ayrildi', web_order_id = v_id, updated_at = now() where id = (v_cc ->> 'id')::uuid and status = 'aktif';
    if not found then raise exception 'Bu Takas Desteği kuponu az önce kullanıldı.'; end if;
    update web_orders set trade_coupon_id = (v_cc ->> 'id')::uuid where id = v_id;
  end if;

  for l in select * from jsonb_array_elements(p -> 'lines') loop
    v_n := v_n + 1;
    v_par := null;
    if nullif(l ->> 'parent_ref', '') is not null then
      v_par := (v_refs ->> (l ->> 'parent_ref'))::uuid;
      if v_par is null then raise exception 'Paket satırı bulunamadı'; end if;
    end if;
    insert into web_order_lines (order_id, line_no, kind, parent_id, product_id, accessory_id, package_id, warranty_package_id, title, qty, unit_price, meta)
    values (v_id, v_n, l ->> 'kind', v_par, nullif(l ->> 'product_id', '')::uuid, nullif(l ->> 'accessory_id', '')::uuid,
            nullif(l ->> 'package_id', '')::uuid, nullif(l ->> 'warranty_package_id', '')::uuid,
            left(l ->> 'title', 160), coalesce((l ->> 'qty')::int, 1), round((l ->> 'unit_price')::numeric, 2), coalesce(l -> 'meta', '{}'))
    returning id into v_lid;
    if nullif(l ->> 'ref', '') is not null then v_refs := v_refs || jsonb_build_object(l ->> 'ref', v_lid); end if;
  end loop;

  v_hold := web_hold_create(v_id, v_min);
  insert into web_order_events (order_id, status_from, status_to, note, actor)
  values (v_id, null, 'odeme_bekliyor', case v_pay when 'havale' then 'Havale/EFT bekleniyor' else 'Mağazada ödenecek' end, 'site');
  return jsonb_build_object('id', v_id, 'order_no', v_no, 'total', v_total, 'pay_deadline', v_hold ->> 'expires_at');
end $function$;

CREATE OR REPLACE FUNCTION public._web_order_to_sale(p_order uuid, p_pay jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o web_orders; l web_order_lines; c web_order_lines; k protection_packages; wp warranty_packages; h stock_holds; ph site_point_holds;
  v_method text := p_pay ->> 'method'; v_amount numeric := (p_pay ->> 'amount')::numeric;
  v_pay_as text := nullif(p_pay ->> 'pay_as', '');
  v_stk boolean := coalesce((_k_rules() ->> 'stack_manual')::boolean, false);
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
  if o.pay_method = 'magaza' and v_pay_as is distinct from 'nakit' and v_pay_as is distinct from 'pos' and v_pay_as is distinct from 'havale' then
    raise exception 'Mağazada ödemenin şeklini seçin (nakit, kart ya da havale)'; end if;
  if v_amount is null or abs(v_amount - o.total) > 0.01 then raise exception 'Ödenen tutar (%) sipariş tutarına (%) eşit değil', v_amount, o.total; end if;
  if o.contact_id is null then raise exception 'Siparişte müşteri yok'; end if;
  if o.points_used > 0 then
    select * into ph from site_point_holds where order_id = o.id and status = 'aktif';
    if ph.id is null or ph.points <> o.points_used then raise exception 'Siparişteki puan ayırması bulunamadı'; end if;
    if o.member_id is null or not _ly_on() then raise exception 'Puan kullanılan siparişte sadakat programı kapalı ya da üye yok'; end if;
  end if;

  -- Ayrılan ürünler satışa geçer. Daha önce satışa çevrilemeyen (ödenmiş) siparişin ayırmaları da ("ödendi; satış bekliyor")
  -- burada açılır; yoksa yeniden denemede cihaz "rezerve" kalır, aksesuar stoğu iki kez düşerdi.
  for h in select * from stock_holds where order_id = o.id
              and (status = 'aktif' or (status = 'satisa_dondu' and reason = 'ödendi; satış bekliyor')) for update loop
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

  -- İndirim kodu: ürün kalemlerine net tutar oranında dağıtılır (kargo hariç), kasadaki gibi kalem indirimi olur.
  -- Koruma paketi ürünleri, paket kuralında "ayrıca iskonto" (stack_manual) kapalıysa koda dahil edilmez (kasadaki fiş iskontosuyla aynı).
  if o.discount > 0 then
    v_base := 0; v_cnt := 0;
    for v_x in select * from jsonb_array_elements(v_items || v_accs) loop
      if (v_stk or not (v_x ? 'kb')) and (o.trade_coupon_id is null or v_x ? 'product_id') then  -- 222: takas kuponu yalnız telefona
        v_cnt := v_cnt + 1;
        v_base := v_base + coalesce((v_x ->> 'qty')::int, 1) * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric;
      end if;
    end loop;
    if v_cnt = 0 or o.discount > v_base + 0.001 then raise exception 'İndirim kodu tutarı (%) indirime açık ürün toplamından (%) büyük', o.discount, v_base; end if;
    v_left := o.discount; v_i := 0; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_items) loop
      if (v_stk or not (v_x ? 'kb')) and (o.trade_coupon_id is null or v_x ? 'product_id') then  -- 222: takas kuponu yalnız telefona
        v_i := v_i + 1;
        v_pts := case when v_i = v_cnt then v_left else round(o.discount * ((v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
        v_left := v_left - v_pts;
        v_x := v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts);
      end if;
      v_arr := v_arr || v_x;
    end loop;
    v_items := v_arr; v_arr := '[]';
    for v_x in select * from jsonb_array_elements(v_accs) loop
      if (v_stk or not (v_x ? 'kb')) and (o.trade_coupon_id is null or v_x ? 'product_id') then  -- 222: takas kuponu yalnız telefona
        v_i := v_i + 1;
        v_pts := case when v_i = v_cnt then v_left
                      else round(o.discount * ((v_x ->> 'qty')::int * (v_x ->> 'price')::numeric - (v_x ->> 'discount')::numeric) / v_base, 2) end;
        v_left := v_left - v_pts;
        v_x := v_x || jsonb_build_object('discount', (v_x ->> 'discount')::numeric + v_pts);
      end if;
      v_arr := v_arr || v_x;
    end loop;
    v_accs := v_arr;
    v_net := v_net - o.discount;
  end if;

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
    'payments', jsonb_build_array(jsonb_build_object('method', case when o.pay_method = 'magaza' then v_pay_as else 'havale' end, 'amount', o.total)),
    'note', 'Web sitesi · ' || o.order_no, 'staff', v_staff, 'sold_at', now());

  if not has_perm('make_sale') then raise exception 'Web Sitesi personelinin satış yetkisi yok (make_sale)'; end if;
  if jsonb_array_length(v_ws) > 0 and not has_perm('warranty_use') then raise exception 'Web Sitesi personelinin garanti satma yetkisi yok (warranty_use)'; end if;
  if o.discount > 0 and not has_perm('give_discount') then raise exception 'Web Sitesi personelinin indirim verme yetkisi yok (give_discount); indirim kodlu siparişler için gerekli'; end if;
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
end $function$;

-- ---------------------------------------------------------------- yetkiler
revoke all on function public._tk_rules() from public, anon, authenticated;
revoke all on function public._tk_code() from public, anon, authenticated;
revoke all on function public._tk_err(public.trade_coupons) from public, anon, authenticated;
revoke all on function public._tk_issue(uuid, text, text, text, uuid, text, text, uuid) from public, anon, authenticated;
revoke all on function public._tk_trade_trg() from public, anon, authenticated;
revoke all on function public._tk_sale_cancel_trg() from public, anon, authenticated;
revoke all on function public._tk_order_trg() from public, anon, authenticated;
revoke all on function public._tk_quote(text, numeric) from public, anon, authenticated;
revoke all on function public.web_kod_quote(text, numeric, numeric, numeric) from public, anon, authenticated;
grant execute on function public._tk_quote(text, numeric) to service_role;
grant execute on function public.web_kod_quote(text, numeric, numeric, numeric) to service_role;
revoke all on function public.takas_kampanya_kaydet(jsonb) from public, anon;
revoke all on function public.takas_kupon_liste(int) from public, anon;
revoke all on function public.takas_kupon_olustur(jsonb) from public, anon;
revoke all on function public.takas_kupon_iptal(uuid, text) from public, anon;
revoke all on function public.takas_kupon_bak(text) from public, anon;
revoke all on function public.takas_sale(jsonb) from public, anon;
grant execute on function public.takas_kampanya_kaydet(jsonb), public.takas_kupon_liste(int), public.takas_kupon_olustur(jsonb),
  public.takas_kupon_iptal(uuid, text), public.takas_kupon_bak(text), public.takas_sale(jsonb) to authenticated;
grant execute on function public.takas_destegi_public() to anon, authenticated;
revoke all on public.trade_coupons from anon, authenticated;

insert into public.schema_migrations (num, file) values (222, '222_takas_destegi.sql') on conflict (num) do nothing;
