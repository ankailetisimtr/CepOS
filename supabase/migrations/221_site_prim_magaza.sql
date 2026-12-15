-- 221 · Mağaza aksesuar cirosuna bakan primler site satışlarını saymaz
-- Sahip kararı (16.12.2026): site satışları mağaza hedefine (220) olduğu gibi mağaza primine de sayılmaz.
-- _prim_acc_ciro(…, null) yalnız prim hesabında "mağazanın aksesuar cirosu" için kullanılır:
--   * Aylık mağaza aksesuar ciro hedefi primi (_prim_calc · smon)
--   * Mağaza günlük / aylık aksesuar ciro hedefi primleri (_prim_calc_070)
--   * Kapsamı "mağazanın tüm satışları" olan aksesuar ciro payı (_prim_calc_069)
--   * Prim ekranındaki mağaza aksesuar cirosu ve prim bildirimleri (prim_month, prim_notify2_trg, prim_notify3_trg)
-- Değişiklik: kişi verilmediğinde (mağaza) web sitesi satışları (sales.channel = 'site') sayılmaz.
-- Kişinin kendi cirosu (p_staff dolu) aynen eskisi gibidir. Kapatılmış prim ayları (prim_close) değişmez.
-- Canlıdaki tanım (pg_get_functiondef) kopyalandı; değişen yalnız son satırdaki kişi/mağaza koşuludur.

CREATE OR REPLACE FUNCTION public._prim_acc_ciro(p_from date, p_to date, p_staff uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(sum(l.qty * l.unit_price - l.discount - coalesce((select sum(x.line_value) from sale_accessory_returns x where x.line_id = l.id), 0)), 0)
    from sale_accessory_items l join sales s on s.id = l.sale_id
   where s.status <> 'iptal' and local_date(s.sold_at) between p_from and p_to
     and (case when p_staff is null then s.channel <> 'site' else s.staff_id = p_staff end)
$function$;
revoke all on function public._prim_acc_ciro(date, date, uuid) from public, anon, authenticated;  -- canlıdaki yetkiyle aynı
grant execute on function public._prim_acc_ciro(date, date, uuid) to service_role;

-- CepOS ekranı bu işaretle prim ekranında "web sitesi hariç" notunu gösterir
insert into public.app_settings (key, value) values ('site_prim_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (221, '221_site_prim_magaza.sql') on conflict (num) do nothing;
