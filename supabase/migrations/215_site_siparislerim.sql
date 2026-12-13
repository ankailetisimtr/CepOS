-- 215 · Hesabım: site siparişleri ve sonradan sadakate katılan hesabın portal oturumu
-- Yalnız ekleme: iki yeni fonksiyon. Sipariş, hesabın müşteri kaydına bağlıysa ya da siparişteki telefon hesabın
-- telefonuyla aynıysa listelenir (üye olmadan verilen siparişler de görünür).

create or replace function public.site_orders(p_token text, p_limit integer default 20)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare a site_accounts;
begin
  select * into a from site_accounts where id = _site_account(p_token);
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

revoke all on function public.site_orders(text, integer) from public, anon, authenticated;
grant execute on function public.site_orders(text, integer) to service_role;

-- Site hesabı oturum açıkken sadakat programına katılırsa, aynı anahtarla portal oturumu açar
-- (girişte açılan oturumun eşi; böylece yeniden giriş yapmadan puan, fiş ve izinler görünür).
create or replace function public.site_portal_session(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a site_accounts; s site_sessions; r jsonb := _ly_rules();
begin
  select * into a from site_accounts where id = _site_account(p_token);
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

revoke all on function public.site_portal_session(text) from public, anon, authenticated;
grant execute on function public.site_portal_session(text) to service_role;

insert into public.schema_migrations (num, file) values (215, '215_site_siparislerim.sql') on conflict (num) do nothing;
