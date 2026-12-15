-- 220 · Sistem hesabı (Web Sitesi) personel raporlarından ayrılır; mağaza hedefi yalnız mağaza satışlarıyla
-- Sorun: Site satışlarının yazıldığı "Web Sitesi" kullanıcısı, CepOS'ta gerçek bir çalışan gibi Ekip performansı,
-- hedefler, prim, maaş, eğitim ve "giriş yapmadı" bildirimlerinde görünüyordu.
-- Çözüm:
--   * app_settings.sistem_hesaplari: sistem hesaplarının listesi (JSON dizi). Web Sitesi › Ayarlar'daki
--     "Web Sitesi personeli" seçimiyle kendiliğinden eşitlenir (site_settings.web_staff_id tetikleyicisi).
--     Personel bu listeyi değiştiremez (app_settings'e yazma izni yok).
--   * _sistem_hesabi(id): listede mi?
--   * Personel listeleyen rapor fonksiyonları sistem hesabını atlar (aşağıdaki liste). Fonksiyonlar canlıdaki
--     son hâllerinden kopyalandı; değişen yalnız sistem hesabı süzgeci ve mağaza hedefi satırlarıdır.
--   * Mağaza hedefi (sahip kararı, 16.12.2026): site satışları (sales.channel = 'site') mağaza hedefine sayılmaz.
--     Hedef dışındaki ciro ve rapor toplamları değişmez.
-- Gerçek çalışanlar için hiçbir sonuç değişmez. Sistem hesabı seçilmemişse (liste boş) davranış aynen eskisidir,
-- yalnız mağaza hedefi site satışlarını saymaz.

-- ---------- sistem hesapları ----------
create or replace function public._sistem_hesabi(p_id uuid)
returns boolean language sql stable security definer set search_path to 'public'
as $$
  select p_id is not null and coalesce((select value::jsonb ? p_id::text from app_settings where key = 'sistem_hesaplari'), false)
$$;
revoke all on function public._sistem_hesabi(uuid) from public, anon, authenticated;
grant execute on function public._sistem_hesabi(uuid) to service_role;

create or replace function public._sistem_hesap_esitle()
returns trigger language plpgsql security definer set search_path to 'public'
as $$
declare v text;
begin
  if (case when tg_op = 'DELETE' then old.key else new.key end) <> 'web_staff_id' then return null; end if;
  v := nullif(_site_setting('web_staff_id') #>> '{}', '');
  insert into app_settings (key, value) values ('sistem_hesaplari', case when v is null then '[]' else jsonb_build_array(v)::text end)
    on conflict (key) do update set value = excluded.value;
  return null;
end $$;
revoke all on function public._sistem_hesap_esitle() from public, anon, authenticated;

drop trigger if exists site_settings_sistem_hesap on public.site_settings;
create trigger site_settings_sistem_hesap after insert or update or delete on public.site_settings
  for each row execute function public._sistem_hesap_esitle();

-- ilk değer: şu anki Web Sitesi personeli
insert into public.app_settings (key, value)
  values ('sistem_hesaplari', coalesce((select jsonb_build_array(value #>> '{}')::text from site_settings where key = 'web_staff_id' and nullif(value #>> '{}', '') is not null), '[]'))
  on conflict (key) do update set value = excluded.value;

-- ---------- mağaza hedefi için kategori gerçekleşmesi (site satışları hariç) ----------
create or replace function public._cat_actuals_magaza(p_from date, p_to date, out dev_qty integer, out dev_rev numeric, out acc_qty integer, out acc_rev numeric)
returns record language sql stable security definer set search_path to 'public'
as $$
  select
    (select count(*)::int from sale_items i join sales s on s.id = i.sale_id
      where s.status <> 'iptal' and not i.returned and s.channel <> 'site' and local_date(s.sold_at) between p_from and p_to),
    (select coalesce(sum(i.price - i.discount), 0) from sale_items i join sales s on s.id = i.sale_id
      where s.status <> 'iptal' and not i.returned and s.channel <> 'site' and local_date(s.sold_at) between p_from and p_to),
    (select coalesce(sum(l.qty - l.returned_qty), 0)::int from sale_accessory_items l join sales s on s.id = l.sale_id
      where s.status <> 'iptal' and l.qty > l.returned_qty and s.channel <> 'site' and local_date(s.sold_at) between p_from and p_to),
    (select coalesce(round(sum((l.qty * l.unit_price - l.discount) * (l.qty - l.returned_qty) / l.qty), 2), 0) from sale_accessory_items l join sales s on s.id = l.sale_id
      where s.status <> 'iptal' and l.qty > l.returned_qty and s.channel <> 'site' and local_date(s.sold_at) between p_from and p_to)
$$;
revoke all on function public._cat_actuals_magaza(date, date) from public, anon, authenticated;
grant execute on function public._cat_actuals_magaza(date, date) to service_role;

-- ---------- personel listeleyen fonksiyonlar (canlıdaki tanım + sistem hesabı süzgeci) ----------

-- team_summary
CREATE OR REPLACE FUNCTION public.team_summary(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  if not has_perm('view_all_sales') then raise exception 'Ekip özetini görme yetkiniz yok'; end if;
  select coalesce(jsonb_agg(row order by (row->>'sales_total')::numeric desc), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'staff_id', p.id, 'name', p.full_name,
      'sales_count', (select count(*) from sales s where s.staff_id = p.id and s.status <> 'iptal' and local_date(s.sold_at) between p_from and p_to),
      'sales_total', (select coalesce(sum(s.total), 0) from sales s where s.staff_id = p.id and s.status <> 'iptal' and local_date(s.sold_at) between p_from and p_to),
      'commission',  case when has_perm('view_profit') or has_perm('view_team_perf') then
                       (select coalesce(sum(cm.amount), 0) from commissions cm join sales s on s.id = cm.sale_id
                         where cm.staff_id = p.id and not cm.reversed and local_date(s.sold_at) between p_from and p_to) end,
      'hours', (select coalesce(round(sum(extract(epoch from (coalesce(tc.clock_out, now()) - tc.clock_in))) / 3600, 1), 0)
                  from time_clock tc where tc.staff_id = p.id and local_date(tc.clock_in) between p_from and p_to),
      'on_shift', exists (select 1 from time_clock tc where tc.staff_id = p.id and tc.clock_out is null),
      'tasks_open', (select count(*) from tasks t where t.assigned_to = p.id and t.status in ('acik', 'yapiliyor')),
      'tasks_overdue', (select count(*) from tasks t where t.assigned_to = p.id and t.status in ('acik', 'yapiliyor') and t.due_date < local_date(now()))
    ) as row
    from profiles p where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id)
  ) q;
  return v;
end $function$;

-- target_progress
CREATE OR REPLACE FUNCTION public.target_progress(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_m date := date_trunc('month', p_month)::date; v_e date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
        v_today date := local_date(now()); v_all boolean := has_perm('view_all_sales'); v jsonb;
begin
  if not is_active_user() then raise exception 'Oturum geçersiz'; end if;
  select coalesce(jsonb_agg(r order by (r->>'is_store')::boolean desc, r->>'name'), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'staff_id', null, 'name', 'Mağaza', 'is_store', true,
      'daily_target', t.daily_amount, 'monthly_target', t.monthly_amount, 'count_target', t.monthly_count,
      'month_total', (select coalesce(sum(s.total), 0) from sales s where s.status <> 'iptal' and s.channel <> 'site' and local_date(s.sold_at) between v_m and v_e),
      'month_count', (select count(*) from sales s where s.status <> 'iptal' and s.channel <> 'site' and local_date(s.sold_at) between v_m and v_e),
      'today_total', (select coalesce(sum(s.total), 0) from sales s where s.status <> 'iptal' and s.channel <> 'site' and local_date(s.sold_at) = v_today)) as r
    from (select 1) d left join targets t on t.staff_id is null and t.month = v_m
    where (v_all or has_perm('view_store_targets'))
    union all
    select jsonb_build_object(
      'staff_id', p.id, 'name', p.full_name, 'is_store', false,
      'daily_target', coalesce(t.daily_amount, case when v_m = date_trunc('month', v_today)::date then nullif(st.daily_target, 0) end),
      'monthly_target', coalesce(t.monthly_amount, case when v_m = date_trunc('month', v_today)::date then nullif(st.monthly_target, 0) end),
      'count_target', t.monthly_count,
      'month_total', (select coalesce(sum(s.total), 0) from sales s where s.staff_id = p.id and s.status <> 'iptal' and local_date(s.sold_at) between v_m and v_e),
      'month_count', (select count(*) from sales s where s.staff_id = p.id and s.status <> 'iptal' and local_date(s.sold_at) between v_m and v_e),
      'today_total', (select coalesce(sum(s.total), 0) from sales s where s.staff_id = p.id and s.status <> 'iptal' and local_date(s.sold_at) = v_today)) || _wd_json(p.id, v_m)
    from profiles p left join targets t on t.staff_id = p.id and t.month = v_m left join staff_settings st on st.profile_id = p.id
    where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid())
  ) q;
  return v;
end $function$;

-- target_cat_progress
CREATE OR REPLACE FUNCTION public.target_cat_progress(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_m date := date_trunc('month', p_month)::date; v_e date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
        v_all boolean := has_perm('view_all_sales'); v jsonb;
begin
  if not is_active_user() then raise exception 'Oturum geçersiz'; end if;
  select coalesce(jsonb_agg(r), '[]'::jsonb) into v from (
    select jsonb_build_object('staff_id', null, 'is_store', true,
      'dev_count_target', t.dev_count, 'dev_amount_target', t.dev_amount, 'acc_amount_target', t.acc_amount, 'acc_count_target', t.acc_count,
      'dev_qty', a.dev_qty, 'dev_rev', a.dev_rev, 'acc_qty', a.acc_qty, 'acc_rev', a.acc_rev) as r
    from (select 1) d left join targets t on t.staff_id is null and t.month = v_m cross join lateral _cat_actuals_magaza(v_m, v_e) a
    where (v_all or has_perm('view_store_targets'))
    union all
    select jsonb_build_object('staff_id', p.id, 'is_store', false,
      'dev_count_target', t.dev_count, 'dev_amount_target', null, 'acc_amount_target', t.acc_amount, 'acc_count_target', null, 'acc_daily_target', t.acc_daily,
      'dev_qty', a.dev_qty, 'dev_rev', a.dev_rev, 'acc_qty', a.acc_qty, 'acc_rev', a.acc_rev)
    from profiles p left join targets t on t.staff_id = p.id and t.month = v_m cross join lateral _cat_actuals(p.id, v_m, v_e) a
    where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid())
  ) q;
  return v;
end $function$;

-- _goal_check
CREATE OR REPLACE FUNCTION public._goal_check(p_staff uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_t date := local_date(now()); v_m date := date_trunc('month', local_date(now()))::date;
        v_e date := (date_trunc('month', local_date(now())) + interval '1 month - 1 day')::date;
        v_p text := to_char(local_date(now()), 'YYYY-MM'); v_d text := to_char(local_date(now()), 'YYYY-MM-DD');
        n int := 0; a record; t targets%rowtype; v_dt numeric; v_mt numeric; v_day numeric; v_mon numeric; v_cnt int;
begin
  if not _n_on('hedef') then return 0; end if;

  -- personel
  if p_staff is not null and exists (select 1 from profiles where id = p_staff and active and role <> 'owner' and not _sistem_hesabi(id)) then
    select * into t from targets where staff_id = p_staff and month = v_m;
    v_dt := coalesce(t.daily_amount, (select nullif(daily_target, 0) from staff_settings where profile_id = p_staff));
    v_mt := coalesce(t.monthly_amount, (select nullif(monthly_target, 0) from staff_settings where profile_id = p_staff));
    select coalesce(sum(total) filter (where local_date(sold_at) = v_t), 0), coalesce(sum(total), 0), count(*)
      into v_day, v_mon, v_cnt
      from sales where staff_id = p_staff and status <> 'iptal' and local_date(sold_at) between v_m and v_e;
    select * into a from _cat_actuals(p_staff, v_m, v_e);
    n := n + _goal_done(p_staff, 'gun_ciro', 'günlük satış', v_d, v_day, v_dt, true);
    n := n + _goal_done(p_staff, 'ay_ciro', 'aylık ciro', v_p, v_mon, v_mt, true);
    n := n + _goal_done(p_staff, 'ay_adet', 'aylık satış adedi', v_p, v_cnt, t.monthly_count, false);
    n := n + _goal_done(p_staff, 'ay_cihaz_adet', 'aylık cihaz adedi', v_p, a.dev_qty, t.dev_count, false);
    n := n + _goal_done(p_staff, 'ay_aksesuar_ciro', 'aylık aksesuar cirosu', v_p, a.acc_rev, t.acc_amount, true);
  end if;

  -- mağaza
  t := null;
  select * into t from targets where staff_id is null and month = v_m;
  if found then
    select coalesce(sum(total) filter (where local_date(sold_at) = v_t), 0), coalesce(sum(total), 0), count(*)
      into v_day, v_mon, v_cnt
      from sales where status <> 'iptal' and channel <> 'site' and local_date(sold_at) between v_m and v_e;
    select * into a from _cat_actuals_magaza(v_m, v_e);
    n := n + _goal_done(null, 'gun_ciro', 'günlük satış', v_d, v_day, t.daily_amount, true);
    n := n + _goal_done(null, 'ay_ciro', 'aylık ciro', v_p, v_mon, t.monthly_amount, true);
    n := n + _goal_done(null, 'ay_adet', 'aylık satış adedi', v_p, v_cnt, t.monthly_count, false);
    n := n + _goal_done(null, 'ay_cihaz_adet', 'aylık cihaz adedi', v_p, a.dev_qty, t.dev_count, false);
    n := n + _goal_done(null, 'ay_cihaz_ciro', 'aylık cihaz cirosu', v_p, a.dev_rev, t.dev_amount, true);
    n := n + _goal_done(null, 'ay_aksesuar_ciro', 'aylık aksesuar cirosu', v_p, a.acc_rev, t.acc_amount, true);
    n := n + _goal_done(null, 'ay_aksesuar_adet', 'aylık aksesuar adedi', v_p, a.acc_qty, t.acc_count, false);
  end if;
  return n;
end $function$;

-- notif_goal_mid
CREATE OR REPLACE FUNCTION public.notif_goal_mid(p_date date DEFAULT NULL::date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_d date := coalesce(p_date, local_date(now())); v_m date; v_e date; v_left int; v_fr numeric; n int := 0;
        r record; t targets%rowtype; a record; v_mt numeric; v_mon numeric; v_parts text[]; v_mgr text[] := '{}'; v_store text[];
begin
  perform _cron_guard();
  if extract(day from v_d) <> 15 or not _n_on('hedef_ara') then return 0; end if;
  v_m := date_trunc('month', v_d)::date; v_e := (v_m + interval '1 month - 1 day')::date;
  v_left := v_e - v_d + 1;                                       -- bugün dahil kalan gün
  v_fr := (v_d - v_m)::numeric / (v_e - v_m + 1);                -- geçen günlerin ay içindeki oranı
  if not _once('hedef-ara:' || to_char(v_m, 'YYYY-MM')) then return 0; end if;

  for r in select p.id from profiles p where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id) loop
    t := null; select * into t from targets where staff_id = r.id and month = v_m;
    v_mt := coalesce(t.monthly_amount, (select nullif(monthly_target, 0) from staff_settings where profile_id = r.id));
    select coalesce(sum(total), 0) into v_mon from sales where staff_id = r.id and status <> 'iptal' and local_date(sold_at) between v_m and v_d - 1;
    select * into a from _cat_actuals(r.id, v_m, v_d - 1);
    v_parts := '{}';
    if v_mt > 0 and v_mon < v_mt * v_fr then
      v_parts := v_parts || ('ciro ' || _tl(v_mon) || ' / ' || _tl(v_mt) || ' → günde ' || _tl(ceil((v_mt - v_mon) / v_left)));
    end if;
    if t.dev_count > 0 and a.dev_qty < t.dev_count * v_fr then
      v_parts := v_parts || ('cihaz ' || a.dev_qty || ' / ' || t.dev_count || ' adet → günde ' || _num1((t.dev_count - a.dev_qty)::numeric / v_left) || ' adet');
    end if;
    if t.acc_amount > 0 and a.acc_rev < t.acc_amount * v_fr then
      v_parts := v_parts || ('aksesuar ' || _tl(a.acc_rev) || ' / ' || _tl(t.acc_amount) || ' → günde ' || _tl(ceil((t.acc_amount - a.acc_rev) / v_left)));
    end if;
    continue when cardinality(v_parts) = 0;
    n := n + _notify(r.id, 'hedef', 'Ay ortası: hedefin gerisindesiniz',
                     'Hedefe ulaşmak için kalan ' || v_left || ' günde: ' || array_to_string(v_parts, ' · '), 'targets', null, 'normal', null);
    v_mgr := v_mgr || (_pname(r.id) || ' (' || array_to_string(v_parts, ', ') || ')');
  end loop;

  -- mağaza
  t := null; select * into t from targets where staff_id is null and month = v_m;
  if found then
    select coalesce(sum(total), 0) into v_mon from sales where status <> 'iptal' and channel <> 'site' and local_date(sold_at) between v_m and v_d - 1;
    select * into a from _cat_actuals_magaza(v_m, v_d - 1);
    v_store := '{}';
    if t.monthly_amount > 0 and v_mon < t.monthly_amount * v_fr then v_store := v_store || ('ciro ' || _tl(v_mon) || ' / ' || _tl(t.monthly_amount) || ' → günde ' || _tl(ceil((t.monthly_amount - v_mon) / v_left))); end if;
    if t.dev_count > 0 and a.dev_qty < t.dev_count * v_fr then v_store := v_store || ('cihaz ' || a.dev_qty || ' / ' || t.dev_count || ' adet → günde ' || _num1((t.dev_count - a.dev_qty)::numeric / v_left)); end if;
    if t.dev_amount > 0 and a.dev_rev < t.dev_amount * v_fr then v_store := v_store || ('cihaz cirosu ' || _tl(a.dev_rev) || ' / ' || _tl(t.dev_amount) || ' → günde ' || _tl(ceil((t.dev_amount - a.dev_rev) / v_left))); end if;
    if t.acc_amount > 0 and a.acc_rev < t.acc_amount * v_fr then v_store := v_store || ('aksesuar cirosu ' || _tl(a.acc_rev) || ' / ' || _tl(t.acc_amount) || ' → günde ' || _tl(ceil((t.acc_amount - a.acc_rev) / v_left))); end if;
    if t.acc_count > 0 and a.acc_qty < t.acc_count * v_fr then v_store := v_store || ('aksesuar ' || a.acc_qty || ' / ' || t.acc_count || ' adet → günde ' || _num1((t.acc_count - a.acc_qty)::numeric / v_left)); end if;
    if cardinality(v_store) > 0 then
      n := n + _notify_perm('view_all_sales', 'hedef', 'Ay ortası: mağaza hedefin gerisinde', 'Kalan ' || v_left || ' günde: ' || array_to_string(v_store, ' · '), 'targets', null, 'normal', null);
    end if;
  end if;
  if cardinality(v_mgr) > 0 then
    n := n + _notify_perm('manage_targets', 'hedef', 'Ay ortası: hedefin gerisindeki personel', array_to_string(v_mgr, ' · '), 'targets', null, 'normal', null);
  end if;
  return n;
end $function$;

-- staff_scorecard
CREATE OR REPLACE FUNCTION public.staff_scorecard(p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare d0 date := date_trunc('month', coalesce(p_month, local_date(now())))::date; d1 date; v_all boolean := has_perm('view_scorecards');
  v_rows jsonb; v_camp jsonb;
begin
  if not is_active_user() or not (v_all or has_perm('view_own_scorecard')) then raise exception 'Yetkiniz yok'; end if;
  d1 := (d0 + interval '1 month' - interval '1 day')::date;
  if d0 > local_date(now()) then raise exception 'Gelecek ay seçilemez'; end if;
  if d0 < (local_date(now()) - interval '25 months')::date then raise exception 'En çok 2 yıl öncesi seçilebilir'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'name', name, 'active', active) order by array_position(array['sadakat', 'koruma', 'garanti', 'al3ode2', 'al1b1', 'hediye_ceki', 'eski_model', 'ozel_indirim'], kind)), '[]')
    into v_camp from campaigns;

  with st as (
    select p.id, p.full_name, p.role from profiles p
     where p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid())
       and (coalesce(p.active, true) or exists (select 1 from sales s where s.staff_id = p.id and local_date(s.sold_at) between d0 and d1))),
  sl as (select s.* from sales s where s.status <> 'iptal' and local_date(s.sold_at) between d0 and d1),
  dv as (select si.sale_id, count(*) n from sale_items si join sl on sl.id = si.sale_id where not si.returned group by si.sale_id),
  ac as (select sa.sale_id, sum(sa.qty - coalesce(sa.returned_qty, 0)) q, sum(sa.unit_price * sa.qty - coalesce(sa.discount, 0)) rev
           from sale_accessory_items sa join sl on sl.id = sa.sale_id join accessories a on a.id = sa.accessory_id
          where not coalesce(a.is_service, false) and sa.qty > coalesce(sa.returned_qty, 0) group by sa.sale_id),
  m as (
    select st.id, st.full_name, st.role,
      (select count(*) from sl where sl.staff_id = st.id) sales_n,
      (select coalesce(sum(sl.total), 0) from sl where sl.staff_id = st.id) revenue,
      (select coalesce(sum(dv.n), 0) from dv join sl on sl.id = dv.sale_id where sl.staff_id = st.id) dev_n,
      (select coalesce(sum(ac.q), 0) from ac join sl on sl.id = ac.sale_id where sl.staff_id = st.id) acc_n,
      (select coalesce(sum(ac.rev), 0) from ac join sl on sl.id = ac.sale_id where sl.staff_id = st.id) acc_rev,
      (select count(*) from sale_returns r join sales s on s.id = r.sale_id where s.staff_id = st.id and local_date(r.returned_at) between d0 and d1) ret_n,
      (select coalesce(sum(r.refund_amount), 0) from sale_returns r join sales s on s.id = r.sale_id where s.staff_id = st.id and local_date(r.returned_at) between d0 and d1) ret_amt,
      (select coalesce(sum(c.amount), 0) from commissions c join sl on sl.id = c.sale_id where c.staff_id = st.id and not coalesce(c.reversed, false)) prim,
      (select count(*) from dv join sl on sl.id = dv.sale_id where sl.staff_id = st.id) dev_sales,
      (select count(*) from dv join sl on sl.id = dv.sale_id where sl.staff_id = st.id and exists (select 1 from ac where ac.sale_id = dv.sale_id)) att_acc,
      (select count(*) from dv join sl on sl.id = dv.sale_id where sl.staff_id = st.id and exists (select 1 from protection_sales ps where ps.sale_id = dv.sale_id)) att_prot,
      (select count(*) from dv join sl on sl.id = dv.sale_id where sl.staff_id = st.id and exists (select 1 from warranties w where w.sale_id = dv.sale_id and w.status <> 'iptal')) att_war,
      (select count(*) from sl where sl.staff_id = st.id and sl.customer_id is not null) cust_sales,
      (select count(*) from sl where sl.staff_id = st.id and sl.loyalty_member is not null) ly_sales,
      (select count(*) from loyalty_members lm where lm.joined_by = st.id and local_date(lm.joined_at) between d0 and d1) new_members,
      jsonb_build_object(
        'sadakat', (select count(*) from sl where sl.staff_id = st.id and sl.loyalty_member is not null),
        'koruma', (select count(*) from protection_sales ps join sl on sl.id = ps.sale_id where sl.staff_id = st.id),
        'garanti', (select count(*) from warranties w where w.created_by = st.id and w.status <> 'iptal' and local_date(w.created_at) between d0 and d1),
        'al3ode2', (select count(*) from m3_sales x join sl on sl.id = x.sale_id where sl.staff_id = st.id and coalesce(x.kind, 'al3ode2') = 'al3ode2'),
        'al1b1', (select count(*) from m3_sales x join sl on sl.id = x.sale_id where sl.staff_id = st.id and x.kind = 'al1b1'),
        'hediye_ceki', (select count(*) from gift_card_moves g where g.actor = st.id and g.kind = 'yukleme' and coalesce(g.paid_part, 0) > 0 and local_date(g.created_at) between d0 and d1),
        'eski_model', (select count(distinct sa.sale_id) from sale_accessory_items sa join sl on sl.id = sa.sale_id where sl.staff_id = st.id and coalesce(sa.om, 0) > 0),
        'ozel_indirim', (select count(*) from special_discounts x join sl on sl.id = x.sale_id where x.staff_id = st.id)) camp,
      (select count(*) from call_logs l where l.created_by = st.id and local_date(l.created_at) between d0 and d1) calls,
      (select count(*) from call_logs l where l.created_by = st.id and l.result in ('ulasildi', 'mesaj') and local_date(l.created_at) between d0 and d1) calls_ok,
      (select count(*) from staff_form_runs r where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status <> 'muaf') forms_n,
      (select count(*) from staff_form_runs r where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status = 'tamam') forms_done,
      (select count(*) from staff_form_runs r where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status = 'kacirildi') forms_missed,
      (select count(*) from staff_form_runs r where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status = 'tamam' and r.late) forms_late,
      (select round(avg(r.score), 1) from staff_form_runs r join staff_forms f on f.id = r.form_id
        where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status = 'tamam' and not f.anonymous and r.score is not null) forms_score,
      (select coalesce(jsonb_agg(z order by z.n desc, z.title), '[]') from (
         select f.id form_id, f.title, f.frequency, f.anonymous, count(*) n,
                count(*) filter (where r.status = 'tamam') done, count(*) filter (where r.status = 'kacirildi') missed,
                count(*) filter (where r.status = 'bekliyor') open, count(*) filter (where r.status = 'tamam' and r.late) late,
                case when f.anonymous then null else round(avg(r.score) filter (where r.status = 'tamam'), 1) end score,
                case when f.anonymous then null else coalesce(sum(r.flags) filter (where r.status = 'tamam'), 0) end flags
           from staff_form_runs r join staff_forms f on f.id = r.form_id
          where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status <> 'muaf'
          group by f.id, f.title, f.frequency, f.anonymous) z) forms_detail,
      (select coalesce(jsonb_agg(y order by y.at desc), '[]') from (
         select r.submitted_at at, f.title form, a.q_text q, a.label, a.note
           from staff_form_answers a join staff_form_runs r on r.id = a.run_id join staff_forms f on f.id = r.form_id
          where r.user_id = st.id and local_date(r.start_at) between d0 and d1 and r.status = 'tamam' and a.flagged and not f.anonymous
          order by r.submitted_at desc, a.sort limit 5) y) forms_flags,
      (select count(distinct local_date(t.clock_in)) from time_clock t where t.staff_id = st.id and local_date(t.clock_in) between d0 and d1) work_days,
      (select count(*) from breaks b where b.user_id = st.id and b.day between d0 and d1) brk_n,
      (select count(*) from breaks b where b.user_id = st.id and b.day between d0 and d1 and coalesce(b.over_sec, 0) > 0) brk_over,
      (select coalesce(round(sum(b.over_sec) / 60.0), 0) from breaks b where b.user_id = st.id and b.day between d0 and d1) brk_over_min,
      (select count(*) from attendance_issues a where a.staff_id = st.id and a.day between d0 and d1 and a.kind = 'gec_giris') late_n,
      (select coalesce(sum(a.minutes), 0) from attendance_issues a where a.staff_id = st.id and a.day between d0 and d1 and a.kind = 'gec_giris') late_min,
      (select count(*) from attendance_issues a where a.staff_id = st.id and a.day between d0 and d1 and a.kind = 'erken_cikis') early_n
    from st)
  select coalesce(jsonb_agg(to_jsonb(m) - case when v_all or m.id = auth.uid() then '' else 'prim' end order by m.revenue desc, m.full_name), '[]') into v_rows from m;

  return jsonb_build_object('month', to_char(d0, 'YYYY-MM'), 'from', d0, 'to', d1, 'today', local_date(now()), 'all', v_all, 'me', auth.uid(),
    'campaigns', v_camp, 'staff', v_rows,
    -- mağaza ortalaması için ekibin tamamı (yalnız toplamlar; kişi adı yok)
    'store', (with sl as (select s.* from sales s join profiles p on p.id = s.staff_id and p.role <> 'owner' and not _sistem_hesabi(p.id)
                           where s.status <> 'iptal' and local_date(s.sold_at) between d0 and d1),
                   dv as (select distinct si.sale_id from sale_items si join sl on sl.id = si.sale_id where not si.returned)
              select jsonb_build_object('people', (select count(distinct staff_id) from sl), 'sales_n', (select count(*) from sl), 'revenue', (select coalesce(sum(total), 0) from sl),
                'dev_sales', (select count(*) from dv),
                'att_acc', (select count(*) from dv where exists (select 1 from sale_accessory_items sa join accessories a on a.id = sa.accessory_id
                                                                   where sa.sale_id = dv.sale_id and not coalesce(a.is_service, false) and sa.qty > coalesce(sa.returned_qty, 0))),
                'att_prot', (select count(*) from dv where exists (select 1 from protection_sales ps where ps.sale_id = dv.sale_id)),
                'att_war', (select count(*) from dv where exists (select 1 from warranties w where w.sale_id = dv.sale_id and w.status <> 'iptal')),
                'ly_sales', (select count(*) from sl where loyalty_member is not null),
                'forms_n', (select count(*) from staff_form_runs r join profiles p on p.id = r.user_id and p.role <> 'owner'
                             where local_date(r.start_at) between d0 and d1 and r.status <> 'muaf'),
                'forms_done', (select count(*) from staff_form_runs r join profiles p on p.id = r.user_id and p.role <> 'owner'
                             where local_date(r.start_at) between d0 and d1 and r.status = 'tamam'),
                'forms_score', (select round(avg(r.score), 1) from staff_form_runs r join staff_forms f on f.id = r.form_id join profiles p on p.id = r.user_id and p.role <> 'owner'
                             where local_date(r.start_at) between d0 and d1 and r.status = 'tamam' and not f.anonymous and r.score is not null))));
end $function$;

-- _n_more
CREATE OR REPLACE FUNCTION public._n_more(p_date date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := 0; r record; v_list text; v_cnt int; v_days int; v_b numeric; v_acc numeric; v_old date; v_due date; e record;
        v_mon boolean := extract(isodow from p_date) = 1;
begin
  -- 7. eğitim gecikmeleri → eğitim yöneticileri: her gün yeni gecikenler, pazartesi tam liste
  if _n_on('egitim_yonetici') then
    select count(*), string_agg(x.name || ' — ' || x.title, ', ' order by x.due, x.name) filter (where x.due = p_date - 1 or v_mon)
      into v_cnt, v_list
      from (select _pname(a.u) as name, t.title, coalesce((select due_date from training_assignments s where s.training_id = t.id and s.user_id = a.u), t.due_date) as due
              from trainings t cross join lateral _training_audience(t.id) a(u)
             where t.active and not exists (select 1 from training_progress g where g.training_id = t.id and g.user_id = a.u and g.completed_version = t.version)) x
     where x.due < p_date;
    if v_list is not null and _once('egitim_yon:' || p_date) then
      n := n + _notify_perm('manage_trainings', 'gorev', case when v_mon then 'Geciken eğitimler · ' || v_cnt else 'Eğitim süresi geçti' end,
        left(v_list, 600) || case when v_mon then '' else ' · toplam geciken: ' || v_cnt end, 'trainings', null, 'normal', null, null);
    end if;
  end if;

  -- 11. iade 3+ gündür kontrol bekliyor
  if _n_on('iade_kontrol') then
    for r in select x.* from (
        select q.id, q.sale_id, q.returned_at, s.sale_no, coalesce(p.model, 'Cihaz') as nm from sale_returns q join sales s on s.id = q.sale_id
          left join sale_items si on si.id = q.sale_item_id left join products p on p.id = si.product_id
         where q.inspection_required and q.inspection_result is null
        union all
        select q.id, q.sale_id, q.returned_at, s.sale_no, _accname(l.accessory_id) from sale_accessory_returns q join sales s on s.id = q.sale_id
          left join sale_accessory_items l on l.id = q.line_id
         where q.inspection_required and q.inspection_result is null) x
       where local_date(x.returned_at) <= p_date - 3 loop
      continue when not _once('iade_kontrol:' || r.id);
      n := n + _notify_perm('void_sale', 'iade', 'İade kontrol bekliyor · ' || r.sale_no,
        r.nm || ' · ' || (p_date - local_date(r.returned_at)) || ' gündür kontrol edilmedi. İade&Değişim > Neden / kontrol.', 'sales', r.sale_id, 'normal', null, null);
    end loop;
  end if;

  -- 19. sipariş N+ gündür talep/aranıyor → sorumluya (yoksa yöneticilere); haftada bir
  if _n_on('siparis_bekleyen') then
    v_days := _n_num('notify_order_days', 5)::int;
    for r in select o.assigned_to as u, count(*) as c, string_agg(coalesce(o.order_no, '') || ' ' || coalesce(o.requested, '') || ' (' || (p_date - local_date(o.created_at)) || ' gün)', ', ' order by o.created_at) as l
               from customer_orders o
              where o.status in ('talep', 'araniyor') and local_date(o.created_at) <= p_date - v_days
                and _once('sip_bek:' || o.id || ':' || ((p_date - local_date(o.created_at)) / 7))
              group by o.assigned_to loop
      if r.u is not null then n := n + _notify(r.u, 'siparis', 'Bekleyen sipariş · ' || r.c, left(r.l, 500) || '. Müşteriye bilgi verin.', 'customer_orders', null, 'normal', null);
      else n := n + _notify_mgr('siparis', 'Bekleyen sipariş · ' || r.c, left(r.l, 500) || ' (sorumlu atanmamış)', 'customer_orders', null, 'normal', null, null); end if;
    end loop;
  end if;

  -- 21. eksik ürünün beklenen tarihi geçti
  if _n_on('eksik_gecikme') then
    for r in select s.assigned_to as u, count(*) as c, string_agg(s.name || ' (' || _ddmm(s.due_date) || ')', ', ' order by s.due_date) as l
               from shortages s where s.status in ('eksik', 'siparis') and s.due_date < p_date and _once('eksik_gec:' || s.id || ':' || s.due_date)
              group by s.assigned_to loop
      if r.u is not null then n := n + _notify(r.u, 'stok', 'Eksik ürün gecikti · ' || r.c, left(r.l, 500) || ' · beklenen tarih geçti.', 'shortages', null, 'normal', null);
      else n := n + _notify_mgr('stok', 'Eksik ürün gecikti · ' || r.c, left(r.l, 500) || ' · beklenen tarih geçti.', 'shortages', null, 'normal', null, null); end if;
    end loop;
  end if;

  -- 27. ayın 5'i: geçmiş ayların ödenmemiş hakedişleri → hakediş yöneticilerine
  if _n_on('hakedis_odenmedi') and extract(day from p_date) = 5 and _once('hak_odenmedi:' || to_char(p_date, 'YYYYMM')) then
    select string_agg(x.nm || ' ' || _tl(x.t), ', ' order by x.t desc), sum(x.t) into v_list, v_b
      from (select _pname(staff_id) as nm, sum(case when kind in ('avans', 'kesinti') then -amount else amount end) as t
              from entitlements where status = 'bekliyor' and period < date_trunc('month', p_date)::date group by staff_id) x where x.t > 0.5;
    if v_list is not null then
      n := n + _notify_perm('manage_entitlements', 'hakedis', 'Ödenmemiş hakedişler · ' || _tl(v_b), 'Geçmiş aylardan bekleyen: ' || left(v_list, 500) || '. Hakedişler > Öde.',
        'entitlements', null, 'normal', null, null);
    end if;
  end if;

  -- 33. firma ödeme vadesi (karttaki vade günü): 3 gün kala ve vade günü/geçince → ödeme yetkililerine
  if _n_on('firma_vade') then
    v_list := null; v_cnt := 0;
    for r in select c.id, c.name, c.payment_term_days as t from contacts c where c.kind::text = 'firma' and coalesce(c.payment_term_days, 0) > 0 loop
      select coalesce(sum(amount), 0) into v_b from party_entries where contact_id = r.id;
      v_b := v_b - coalesce((select sum(remaining_booked_try) from term_debts where supplier_id = r.id and status = 'acik'), 0);
      continue when v_b <= 0.5;
      v_acc := 0; v_old := null;
      for e in select pe.entry_date, pe.amount from party_entries pe
                where pe.contact_id = r.id and pe.amount > 0 and coalesce(pe.ref_table, '') not in ('term_debts')
                  and not (pe.ref_table = 'purchases' and exists (select 1 from purchases pu where pu.id = pe.ref_id and pu.term))
                order by pe.entry_date desc, pe.created_at desc loop
        v_acc := v_acc + e.amount; v_old := e.entry_date;
        exit when v_acc >= v_b - 0.005;
      end loop;
      continue when v_old is null;
      v_due := v_old + r.t;
      continue when not (v_due = p_date + 3 or (v_due <= p_date and (p_date - v_due) % 7 = 0));
      continue when not _once('firma_vade:' || r.id || ':' || v_due || ':' || p_date);
      v_cnt := v_cnt + 1;
      v_list := concat_ws(', ', v_list, r.name || ' ' || _tl(v_b) || ' (vade ' || _ddmm(v_due) || case when v_due < p_date then ', ' || (p_date - v_due) || ' gün geçti' when v_due = p_date then ', bugün' else ', 3 gün kaldı' end || ')');
    end loop;
    if v_cnt > 0 then
      n := n + _notify_perm('manage_expenses', 'odeme', 'Firma ödeme vadesi · ' || v_cnt || ' firma', left(v_list, 600) || '. Ödemeler ekranından ödeyebilirsiniz.',
        'expenses', null, case when v_list like '%geçti%' then 'acil' else 'normal' end, null, null);
    end if;
  end if;

  -- 34. müşteri alacağı N+ gündür açık (pazartesi) → yöneticilere
  if v_mon and _n_on('musteri_alacak') and _once('alacak:' || p_date) then
    v_days := _n_num('notify_receivable_days', 30)::int; v_list := null; v_cnt := 0;
    for r in select c.id, c.name, -sum(pe.amount) as b from contacts c join party_entries pe on pe.contact_id = c.id
              where c.kind::text = 'musteri' group by c.id, c.name having sum(pe.amount) < -0.5 loop
      v_acc := 0; v_old := null;
      for e in select entry_date, amount from party_entries where contact_id = r.id and amount < 0 order by entry_date desc, created_at desc loop
        v_acc := v_acc - e.amount; v_old := e.entry_date; exit when v_acc >= r.b - 0.005;
      end loop;
      continue when v_old is null or v_old > p_date - v_days;
      v_cnt := v_cnt + 1; v_list := concat_ws(', ', v_list, r.name || ' ' || _tl(r.b) || ' (' || (p_date - v_old) || ' gün)');
    end loop;
    if v_cnt > 0 then
      n := n + _notify_mgr('odeme', 'Müşteri alacakları · ' || v_cnt, left(v_list, 600) || '. Ödemeler > alacaklar.', 'expenses', null, 'normal', null, null);
    end if;
  end if;

  -- 40. hareketsiz stok (pazartesi) → maliyet görenlere (sessiz)
  if v_mon and _n_on('hareketsiz') and _once('hareketsiz:' || p_date) then
    v_days := _n_num('notify_idle_days', 60)::int;
    select count(*), sum(coalesce(pc.cost, 0)),
           string_agg(p.model || ' (' || (p_date - p.buy_date) || ' gün)', ', ' order by p.buy_date) filter (where p.id is not null)
      into v_cnt, v_b, v_list
      from (select * from products where status = 'stokta' and owner::text = 'anka' and buy_date <= p_date - v_days order by buy_date limit 500) p
      left join product_costs pc on pc.product_id = p.id;
    if v_cnt > 0 then
      n := n + _notify_perm('view_cost', 'stok', 'Hareketsiz stok · ' || v_cnt || ' cihaz',
        v_days || '+ gündür satılmayan cihazlar · bağlı sermaye ' || _tl(v_b) || ' · ' || left(v_list, 400) || '. Cihazlar > Stok Sağlığı.', 'products', null, 'bilgi', null, null);
    end if;
  end if;

  -- 43. eklenen kullanıcı 3 gündür hiç giriş yapmadı → ekleyene (yoksa sahibe)
  if _n_on('giris_yok') then
    for r in select p.id, p.full_name, p.created_by, u.email from profiles p join auth.users u on u.id = p.id
              where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id) and u.last_sign_in_at is null and u.created_at <= now() - interval '3 days' loop
      continue when not _once('giris_yok:' || r.id);
      if r.created_by is not null and exists (select 1 from profiles where id = r.created_by and active) then
        n := n + _notify(r.created_by, 'denetim', 'Hiç giriş yapmadı · ' || coalesce(nullif(r.full_name, ''), 'Kullanıcı'),
          coalesce(r.email, '') || ' · 3 gündür hiç giriş yapmadı. Giriş bilgilerini ilettiğinizden emin olun veya Yönetim''den şifre sıfırlayın.', 'profiles', r.id, 'bilgi', null);
      else
        n := n + _notify_perm('owner', 'denetim', 'Hiç giriş yapmadı · ' || coalesce(nullif(r.full_name, ''), 'Kullanıcı'),
          coalesce(r.email, '') || ' · 3 gündür hiç giriş yapmadı.', 'profiles', r.id, 'bilgi', null, null);
      end if;
    end loop;
  end if;
  return n;
end $function$;

-- _training_audience
CREATE OR REPLACE FUNCTION public._training_audience(p_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id from profiles p, trainings t
   where t.id = p_id and p.active and p.role <> 'owner' and not _sistem_hesabi(p.id)
     and ((not t.assigned_only and (t.roles is null or p.role::text = any (t.roles)))
          or exists (select 1 from training_assignments a where a.training_id = t.id and a.user_id = p.id))
$function$;

-- prim_month
CREATE OR REPLACE FUNCTION public.prim_month(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare f date := date_trunc('month', p_month)::date; t date; v_all boolean := has_perm('manage_commissions') or has_perm('manage_entitlements') or has_perm('view_team_perf'); v_rows jsonb;
begin
  if not is_active_user() then raise exception 'Giriş gerekli'; end if;
  t := (f + interval '1 month - 1 day')::date;
  if f < _prim_from() then return jsonb_build_object('month', f, 'from', _prim_from(), 'active', false, 'staff', '[]'::jsonb); end if;
  select coalesce(jsonb_agg(b order by b ->> 'name'), '[]') into v_rows
    from (select _prim_calc(p.id, f) b from profiles p
           where p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid())
             and (p.active or exists (select 1 from sales s where s.staff_id = p.id and local_date(s.sold_at) between f and t))) z
   where b is not null;
  return jsonb_build_object('month', f, 'from', _prim_from(), 'active', true, 'staff', v_rows,
    'store', jsonb_build_object('acc_ciro', _prim_acc_ciro(f, t, null),
      'dev_profit', (select coalesce(sum(greatest(0, si.price - si.discount - coalesce(c.cost, 0) - coalesce(c.consignor_share, 0) - _prim_pos_cut(si.id))), 0)
                       from sale_items si join sales s on s.id = si.sale_id left join sale_item_costs c on c.sale_item_id = si.id
                      where not si.returned and s.status <> 'iptal' and local_date(s.sold_at) between f and t)));
end $function$;

-- prim_by_month
CREATE OR REPLACE FUNCTION public.prim_by_month(p_staff uuid DEFAULT NULL::uuid)
 RETURNS TABLE(staff_id uuid, period date, amount numeric, sale_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not is_active_user() then raise exception 'Giriş gerekli'; end if;
  if (p_staff is null or p_staff <> auth.uid()) and not has_perm('manage_entitlements') then
    if p_staff is null then p_staff := auth.uid(); else raise exception 'Başkasının hakedişini görme yetkiniz yok'; end if;
  end if;
  return query
    select c.staff_id, date_trunc('month', local_date(s.sold_at))::date, coalesce(sum(c.amount), 0)::numeric, count(distinct c.sale_id)
      from commissions c join sales s on s.id = c.sale_id join profiles pr on pr.id = c.staff_id and pr.role <> 'owner' and not _sistem_hesabi(pr.id)
     where not c.reversed and (p_staff is null or c.staff_id = p_staff) and local_date(s.sold_at) < _prim_from()
     group by 1, 2
    union all
    select p.id, m.m::date, (b ->> 'total')::numeric, (b ->> 'sales')::bigint
      from profiles p cross join generate_series(_prim_from(), date_trunc('month', local_date(now()))::date, interval '1 month') m(m)
      cross join lateral (select _prim_calc(p.id, m.m::date) b) z
     where p.role <> 'owner' and not _sistem_hesabi(p.id) and (p_staff is null or p.id = p_staff) and b is not null
       and ((b ->> 'total')::numeric > 0 or (b ->> 'sales')::int > 0);
end $function$;

-- payroll_prepare
CREATE OR REPLACE FUNCTION public.payroll_prepare(p_period date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_m date := date_trunc('month', p_period)::date; v_e date; r record; c jsonb;
begin
  if not has_perm('manage_entitlements') then raise exception 'Bordro hazırlama yetkiniz yok'; end if;
  if v_m > date_trunc('month', local_date(now()))::date then raise exception 'İleri bir ayın bordrosu hazırlanamaz'; end if;
  if exists (select 1 from payroll_runs where period = v_m and status = 'kesin') then raise exception 'Bu ayın bordrosu kesinleşmiş; değiştirmek için önce yeniden açın'; end if;
  v_e := (v_m + interval '1 month - 1 day')::date;
  insert into payroll_runs (period) values (v_m) on conflict do nothing;
  for r in select p.id from profiles p left join staff_pay_profiles pf on pf.staff_id = p.id left join staff_profiles sp on sp.staff_id = p.id
            where p.role <> 'owner' and not _sistem_hesabi(p.id) and (p.active or exists (select 1 from entitlements e where e.staff_id = p.id and e.period = v_m and e.status <> 'iptal'))
              and (sp.leave_date is null or sp.leave_date >= v_m) and (pf.hire_date is null or pf.hire_date <= v_e) loop
    c := _payroll_calc(r.id, v_m);
    insert into payroll_lines (period, staff_id, calc, result) values (v_m, r.id, c, _payroll_result(c, '{}'))
    on conflict (period, staff_id) do update set calc = excluded.calc, result = _payroll_result(excluded.calc, payroll_lines.edits), updated_at = now();
  end loop;
  return payroll_get(v_m);
end $function$;

-- _prim_close_do
CREATE OR REPLACE FUNCTION public._prim_close_do(p_period date, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_m date := date_trunc('month', p_period)::date; r record; v_snap jsonb := '{}'; v_tot numeric := 0;
begin
  if exists (select 1 from prim_periods where period = v_m) then return (select snapshot from prim_periods where period = v_m); end if;
  perform set_config('anka.prim_close', '1', true);
  for r in select p.id, p.active, coalesce((select sum(amount) from prim_by_month(p.id) b where b.period = v_m), 0) amt
             from profiles p where p.role <> 'owner' and not _sistem_hesabi(p.id) and (p.active or exists (select 1 from prim_by_month(p.id) b where b.period = v_m and b.amount <> 0)) loop
    v_snap := v_snap || jsonb_build_object(r.id::text, r.amt);
    v_tot := v_tot + r.amt;
    if r.active then
      perform sync_prim(r.id, v_m);
      if r.amt > 0 then
        perform _notify(r.id, 'hakedis', 'Priminiz kesinleşti', to_char(v_m, 'MM.YYYY') || ' primi: ' || _tl2(r.amt), 'prim_periods', null, 'normal', auth.uid());
      end if;
    end if;
    if r.amt <> 0 then perform _sh(r.id, 'prim', to_char(v_m, 'MM.YYYY') || ' primi kesinleşti: ' || _tl2(r.amt)); end if;
  end loop;
  insert into prim_periods (period, snapshot, note) values (v_m, v_snap, nullif(left(btrim(coalesce(p_note, '')), 300), ''));
  perform set_config('anka.prim_close', '0', true);
  return v_snap;
end $function$;

-- staff_overview
CREATE OR REPLACE FUNCTION public.staff_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_all boolean := has_perm('view_staff') or has_perm('manage_staff') or has_perm('manage_entitlements'); v_today date := local_date(now()); v jsonb;
begin
  if not is_active_user() then raise exception 'Oturum geçersiz'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('staff_id', p.id, 'name', p.full_name, 'role', p.role, 'active', p.active,
      'hire_date', pf.hire_date, 'tenure_m', case when pf.hire_date is not null then (extract(year from age(v_today, pf.hire_date)) * 12 + extract(month from age(v_today, pf.hire_date)))::int end,
      'title', sp.title, 'phone', sp.phone, 'email', sp.email, 'leave_date', sp.leave_date, 'contract_end', sp.contract_end, 'probation_end', sp.probation_end,
      'leave', (leave_balance(p.id) - 'per_year' - 'used_by_type'),
      'pend_leave', (select count(*) from leave_requests where staff_id = p.id and status = 'bekliyor'),
      'pend_adv', case when has_perm('manage_entitlements') or p.id = auth.uid() then (select count(*) from advance_requests where staff_id = p.id and status in ('bekliyor', 'onaylandi')) end,
      'on_leave', exists (select 1 from leave_requests where staff_id = p.id and status = 'onaylandi' and v_today = any (dates)),
      'shift', (select jsonb_build_object('s', to_char(min(start_time), 'HH24:MI'), 'e', to_char(max(end_time), 'HH24:MI'), 'st', min(status)) from shifts where staff_id = p.id and shift_date = v_today having count(*) > 0),
      'clocked', exists (select 1 from time_clock where staff_id = p.id and clock_out is null),
      'docs_exp', case when has_perm('manage_staff') or p.id = auth.uid() then (select count(*) from staff_docs where staff_id = p.id and expires_on is not null and expires_on <= v_today + 30) end
    ) order by p.active desc, p.full_name), '[]') into v
    from profiles p left join staff_pay_profiles pf on pf.staff_id = p.id left join staff_profiles sp on sp.staff_id = p.id
   where p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid());
  return v;
end $function$;

-- staff_work_days
CREATE OR REPLACE FUNCTION public.staff_work_days(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_m date := date_trunc('month', p_month)::date; v_all boolean := has_perm('manage_shifts') or has_perm('manage_entitlements') or has_perm('view_all_sales'); v jsonb;
begin
  if not is_active_user() then raise exception 'Oturum geçersiz'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('staff_id', p.id, 'name', p.full_name) || _wd_json(p.id, v_m) order by p.full_name), '[]'::jsonb) into v
    from profiles p where p.active and p.role <> 'owner' and not _sistem_hesabi(p.id) and (v_all or p.id = auth.uid());
  return v;
end $function$;

-- ---------- Web Sitesi › Rapor ----------
-- Seçilen tarih aralığında (sipariş tarihi) site siparişlerinin özeti. Gerçekleşen = ödendi, hazırlanıyor, kargoda, teslim edildi.
create or replace function public.site_rapor(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v jsonb;
begin
  if not (is_active_user() and (has_perm('manage_site_orders') or has_perm('view_all_sales'))) then raise exception 'Web sitesi raporunu görme yetkiniz yok'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 4000 then raise exception 'Geçerli bir tarih aralığı seçin'; end if;
  with o as (
    select w.*, w.status in ('odendi', 'hazirlaniyor', 'kargoda', 'teslim_edildi') as ok,
           w.status = 'iptal' and exists (select 1 from web_order_events e where e.order_id = w.id and e.status_from = 'odeme_bekliyor'
                                            and e.status_to = 'iptal' and e.actor = 'sistem') as sure
      from web_orders w where local_date(w.created_at) between p_from and p_to),
  g as (select * from o where ok),
  ln as (select l.kind, l.title, sum(l.qty) q, sum(l.qty * l.unit_price - l.discount) r
           from web_order_lines l join g on g.id = l.order_id where l.parent_id is null group by 1, 2)
  select jsonb_build_object(
    'from', p_from, 'to', p_to,
    'siparis', (select count(*) from o),
    'gerceklesen', (select count(*) from g),
    'ciro', (select coalesce(sum(total), 0) from g),
    'ortalama', (select coalesce(round(avg(total), 2), 0) from g),
    'bekleyen', (select count(*) from o where status = 'odeme_bekliyor'),
    'bekleyen_tutar', (select coalesce(sum(total), 0) from o where status = 'odeme_bekliyor'),
    'iptal', (select count(*) from o where status = 'iptal'),
    'sure_doldu', (select count(*) from o where sure),
    'iade', (select count(*) from o where status = 'iade'),
    'iade_tutar', (select coalesce(sum(total), 0) from o where status = 'iade'),
    'kargo_ucreti', (select coalesce(sum(shipping_fee), 0) from g),
    'indirim', (select coalesce(sum(discount), 0) from g),
    'puan', (select coalesce(sum(points_used), 0) from g),
    'odeme', (select coalesce(jsonb_agg(jsonb_build_object('k', pay_method, 'n', n, 't', t) order by t desc), '[]')
                from (select pay_method, count(*) n, sum(total) t from g group by 1) x),
    'teslim', (select coalesce(jsonb_agg(jsonb_build_object('k', delivery, 'n', n, 't', t) order by n desc), '[]')
                from (select delivery, count(*) n, sum(total) t from g group by 1) x),
    'kodlar', (select coalesce(jsonb_agg(jsonb_build_object('k', coupon_code, 'n', n, 't', t) order by n desc), '[]')
                from (select coupon_code, count(*) n, sum(discount) t from g where coupon_code is not null group by 1) x),
    'urunler', (select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'title', title, 'q', q, 'r', r) order by r desc), '[]')
                from (select * from ln order by r desc limit 15) x),
    'gunluk', (select coalesce(jsonb_agg(jsonb_build_object('d', d, 'n', n, 't', t) order by d), '[]')
                from (select local_date(created_at) d, count(*) n, sum(total) t from g group by 1) x)
  ) into v;
  return v;
end $$;
revoke all on function public.site_rapor(date, date) from public, anon;
grant execute on function public.site_rapor(date, date) to authenticated;
-- CepOS ekranı bu işaretle sistem hesabını personel listelerinden çıkarır ve Web Sitesi › Rapor'u gösterir
insert into public.app_settings (key, value) values ('site_rapor_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (220, '220_site_sistem_hesabi.sql') on conflict (num) do nothing;
