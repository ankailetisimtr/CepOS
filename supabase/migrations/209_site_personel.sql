-- 209 · CepOS "Web Sitesi" bölümü için personel işlemleri  (E11, birinci parça)
-- Yeni yetkiler, sipariş durumu işlemleri (havale onayı, hazırlanıyor, kargo, teslim, iptal), sipariş bildirimleri.
-- Mevcut fonksiyonlar değişmez.

-- Yetkiler (sahip her zaman yetkili; müdür ve personelde kapalı başlar, Yönetim › Yetkiler'den açılır)
insert into public.role_permissions (role, permission, label, allowed) values
  ('manager', 'manage_site_orders', 'Web sitesi siparişlerini yönetir (havale onayı, kargo, iptal)', false),
  ('staff',   'manage_site_orders', 'Web sitesi siparişlerini yönetir (havale onayı, kargo, iptal)', false),
  ('manager', 'manage_site', 'Web sitesi içeriğini ve ayarlarını yönetir', false),
  ('staff',   'manage_site', 'Web sitesi içeriğini ve ayarlarını yönetir', false)
on conflict (role, permission) do nothing;

-- CepOS ekranı bu işaretle "Web Sitesi" bölümünü gösterir (kurulmadan önce bölüm görünmez)
insert into public.app_settings (key, value) values ('site_v', '1') on conflict (key) do nothing;

-- Sipariş geçmişine kayıt (personel adıyla)
create or replace function public._site_event(p_order uuid, p_from text, p_to text, p_note text)
returns void language sql security definer set search_path to 'public'
as $$ insert into web_order_events (order_id, status_from, status_to, note, actor)
      values (p_order, p_from, p_to, p_note, coalesce((select full_name from profiles where id = auth.uid()), 'personel')) $$;

-- Havale onayı ya da (ödenmiş ama satışa çevrilememiş siparişte, sorun giderildikten sonra) yeniden deneme
create or replace function public.web_order_convert(p_order uuid)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare o web_orders;
begin
  if not (is_active_user() and has_perm('manage_site_orders')) then raise exception 'Site siparişlerini yönetme yetkiniz yok'; end if;
  select * into o from web_orders where id = p_order;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if o.sale_id is not null then raise exception 'Bu sipariş zaten satışa çevrildi'; end if;
  if o.status = 'odeme_bekliyor' and o.pay_method <> 'havale' then raise exception 'Kartla ödenen siparişin onayı PayTR''den gelir'; end if;
  if o.status not in ('odeme_bekliyor', 'odendi') then raise exception 'Sipariş durumu uygun değil (%)', o.status; end if;
  return web_order_paid(p_order, jsonb_build_object('method', o.pay_method, 'amount', o.total,
                        'actor', coalesce((select full_name from profiles where id = auth.uid()), 'personel')));
end $$;

-- Durum değişikliği.  p: {note, carrier, tracking}
create or replace function public.web_order_set_status(p_order uuid, p_status text, p jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare o web_orders; v_note text := nullif(left(trim(coalesce(p ->> 'note', '')), 300), '');
        v_trk text := nullif(left(trim(coalesce(p ->> 'tracking', '')), 60), ''); v_car text := nullif(left(trim(coalesce(p ->> 'carrier', '')), 40), '');
begin
  if not (is_active_user() and has_perm('manage_site_orders')) then raise exception 'Site siparişlerini yönetme yetkiniz yok'; end if;
  select * into o from web_orders where id = p_order for update;
  if o.id is null then raise exception 'Sipariş bulunamadı'; end if;
  if p_status = o.status then raise exception 'Sipariş zaten bu durumda'; end if;
  if p_status = 'iptal' then
    if o.status <> 'odeme_bekliyor' then
      raise exception 'Ödenmiş sipariş buradan iptal edilmez; iade İade ve Değişim ekranından satış üzerinden yapılır'; end if;
    perform web_hold_release(o.id, 'personel iptali');
  elsif p_status = 'hazirlaniyor' then
    if o.status <> 'odendi' then raise exception 'Önce ödeme onaylanmalı'; end if;
    if o.sale_id is null then raise exception 'Sipariş satışa çevrilmemiş; önce sorunu giderip "Yeniden dene" deyin'; end if;
  elsif p_status = 'kargoda' then
    if o.delivery <> 'kargo' then raise exception 'Bu sipariş mağazadan teslim'; end if;
    if o.status not in ('odendi', 'hazirlaniyor') or o.sale_id is null then raise exception 'Sipariş kargoya hazır değil'; end if;
    if v_trk is null then raise exception 'Kargo takip numarasını yazın'; end if;
    update web_orders set cargo = cargo || jsonb_build_object('carrier', v_car, 'tracking', v_trk, 'shipped_at', now()) where id = o.id;
  elsif p_status = 'teslim_edildi' then
    if o.sale_id is null then raise exception 'Sipariş satışa çevrilmemiş'; end if;
    if (o.delivery = 'kargo' and o.status <> 'kargoda') or (o.delivery = 'magaza' and o.status not in ('odendi', 'hazirlaniyor')) then
      raise exception 'Sipariş teslim aşamasında değil'; end if;
    update web_orders set cargo = cargo || jsonb_build_object('delivered_at', now()) where id = o.id;
  else
    raise exception 'Geçersiz durum';
  end if;
  update web_orders set status = p_status, updated_at = now() where id = o.id;
  perform _site_event(o.id, o.status, p_status, coalesce(v_note, case when v_trk is not null then coalesce(v_car || ' · ', '') || v_trk end));
  return jsonb_build_object('ok', true, 'status', p_status);
end $$;

-- Ayarlar ekranı: Web Sitesi personeli satış yapabilecek durumda mı?
create or replace function public.site_staff_check()
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v uuid := nullif(_site_setting('web_staff_id') #>> '{}', '')::uuid; pr profiles; ok_perm boolean;
begin
  if not (is_active_user() and (has_perm('manage_site') or has_perm('manage_site_orders'))) then raise exception 'Yetkiniz yok'; end if;
  select * into pr from profiles where id = v;
  if pr.id is null then return jsonb_build_object('set', false); end if;
  return jsonb_build_object('set', true, 'name', pr.full_name, 'active', pr.active, 'role', pr.role,
    'make_sale', pr.role = 'owner' or coalesce((select allowed from role_permissions where role = pr.role and permission = 'make_sale'), false),
    'warranty_use', pr.role = 'owner' or coalesce((select allowed from role_permissions where role = pr.role and permission = 'warranty_use'), false),
    'commission', coalesce((select commission_rate from staff_settings where profile_id = pr.id), 0),
    'mfa', exists (select 1 from auth.mfa_factors f where f.user_id = pr.id and f.status::text = 'verified'));
end $$;

-- Bildirim: ödenen site siparişi, satışa çevrilemeyen sipariş (acil), havale bekleyen sipariş
create or replace function public.web_order_notify_trg()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
begin
  if tg_op = 'INSERT' then
    if new.pay_method = 'havale' then
      perform _notify_all('satis', 'Site siparişi · havale bekleniyor · ' || new.order_no,
        coalesce(new.customer ->> 'name', 'Müşteri') || ' · ' || to_char(new.total, 'FM999999990.00') || ' ₺', 'web_orders', new.id, 'normal', null);
    end if;
  elsif new.status = 'odendi' and old.status is distinct from 'odendi' then
    if new.sale_id is null then
      perform _notify_all('satis', 'Site siparişi satışa çevrilemedi · ' || new.order_no,
        'Para alındı; Web Sitesi › Siparişler''den kontrol edin', 'web_orders', new.id, 'acil', null);
    else
      perform _notify_all('satis', 'Yeni site siparişi · ' || new.order_no,
        coalesce(new.customer ->> 'name', 'Müşteri') || ' · ' || to_char(new.total, 'FM999999990.00') || ' ₺ · ' || case new.delivery when 'magaza' then 'mağazadan teslim' else 'kargo' end,
        'web_orders', new.id, 'normal', null);
    end if;
  end if;
  return null;
exception when others then
  raise warning 'Bildirim oluşturulamadı (%): %', tg_name, sqlerrm;   -- bildirim hatası işlemi durdurmaz
  return null;
end $$;
drop trigger if exists web_order_notify on public.web_orders;
create trigger web_order_notify after insert or update of status on public.web_orders for each row execute function public.web_order_notify_trg();

revoke all on function public._site_event(uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.web_order_notify_trg() from public, anon, authenticated;
revoke all on function public.web_order_convert(uuid) from public, anon;
revoke all on function public.web_order_set_status(uuid, text, jsonb) from public, anon;
revoke all on function public.site_staff_check() from public, anon;
grant execute on function public.web_order_convert(uuid) to authenticated, service_role;
grant execute on function public.web_order_set_status(uuid, text, jsonb) to authenticated, service_role;
grant execute on function public.site_staff_check() to authenticated;

-- Koruma paketinin kanalı (mağaza / site / ikisi). Paket kaydetme fonksiyonu kanalı bilmez; kanal ayrı kaydedilir.
create or replace function public.protection_package_set_channel(p_id uuid, p_channel text)
returns void language plpgsql security definer set search_path to 'public'
as $$
begin
  if not (is_active_user() and has_perm('manage_protection')) then raise exception 'Koruma paketlerini yönetme yetkiniz yok'; end if;
  if p_channel not in ('magaza', 'site', 'ikisi') then raise exception 'Geçersiz kanal'; end if;
  update protection_packages set channel = p_channel where id = p_id;
  if not found then raise exception 'Paket bulunamadı'; end if;
end $$;
revoke all on function public.protection_package_set_channel(uuid, text) from public, anon;
grant execute on function public.protection_package_set_channel(uuid, text) to authenticated;

insert into public.schema_migrations (num, file) values (209, '209_site_personel.sql') on conflict (num) do nothing;
