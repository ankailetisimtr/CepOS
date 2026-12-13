-- 214 · Site sipariş e-postaları: hangi siparişe hangi e-postanın gittiği
-- Yalnız ekleme: yeni tablo ve iki yeni fonksiyon. Mevcut e-posta kuyruğu (email_queue) ve
-- "eposta" sunucu fonksiyonu değişmez; site e-postaları site sunucusu kendi Resend anahtarıyla gönderir.
-- Türler: alindi (sipariş alındı), odendi (ödeme onaylandı), kargoda, teslim, iptal.

create table if not exists public.web_order_mails (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.web_orders (id) on delete cascade,
  kind text not null check (kind in ('alindi', 'odendi', 'kargoda', 'teslim', 'iptal')),
  status text not null check (status in ('gonderildi', 'hata', 'atlandi')),
  tries integer not null default 1 check (tries >= 0),
  ref text,              -- Resend gönderim kimliği
  error text check (error is null or char_length(error) <= 300),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (order_id, kind)
);
create index if not exists web_order_mails_order_idx on public.web_order_mails (order_id);

alter table public.web_order_mails enable row level security;
revoke all on public.web_order_mails from anon, authenticated;
grant select on public.web_order_mails to authenticated;
drop policy if exists web_order_mails_sel on public.web_order_mails;
create policy web_order_mails_sel on public.web_order_mails for select to authenticated
  using (has_perm('manage_site_orders'));

-- Gönderilmesi gereken e-postalar (en eskiden yeniye). Son 3 gündeki sipariş ve durum değişiklikleri;
-- gönderilmiş, atlanmış ya da 5 kez denenmiş olanlar gelmez. Yalnız site sunucusu çağırır.
create or replace function public.web_order_mail_due(p_limit integer default 20)
returns table (order_id uuid, kind text, at timestamptz)
language sql stable security definer set search_path to 'public'
as $$
  with ev as (
    select o.id as order_id, 'alindi'::text as kind, o.created_at as at
      from web_orders o
     where o.created_at > now() - interval '3 days'
    union all
    select e.order_id,
           case e.status_to when 'odendi' then 'odendi' when 'kargoda' then 'kargoda'
                            when 'teslim_edildi' then 'teslim' when 'iptal' then 'iptal' end,
           min(e.created_at)
      from web_order_events e
     where e.created_at > now() - interval '3 days'
       and e.status_to in ('odendi', 'kargoda', 'teslim_edildi', 'iptal')
       and e.status_from is distinct from e.status_to
     group by e.order_id, e.status_to
  )
  select ev.order_id, ev.kind, ev.at
    from ev
    join web_orders o on o.id = ev.order_id
   where nullif(trim(o.customer ->> 'email'), '') is not null
     and not exists (select 1 from web_order_mails m
                      where m.order_id = ev.order_id and m.kind = ev.kind
                        and (m.status in ('gonderildi', 'atlandi') or m.tries >= 5))
   order by ev.at
   limit greatest(1, least(coalesce(p_limit, 20), 100))
$$;

-- Gönderim sonucunu yazar (ok: gönderildi, ok=false: hata, p_skip: atlandı). Yalnız site sunucusu çağırır.
create or replace function public.web_order_mail_mark(p_order uuid, p_kind text, p_ok boolean,
                                                      p_ref text default null, p_error text default null,
                                                      p_skip boolean default false)
returns void
language plpgsql security definer set search_path to 'public'
as $$
declare v_st text := case when p_skip then 'atlandi' when p_ok then 'gonderildi' else 'hata' end;
begin
  insert into web_order_mails (order_id, kind, status, ref, error)
  values (p_order, p_kind, v_st, left(p_ref, 100), left(p_error, 300))
  on conflict (order_id, kind) do update
    set status = excluded.status,
        tries = web_order_mails.tries + 1,
        ref = coalesce(excluded.ref, web_order_mails.ref),
        error = excluded.error,
        updated_at = now()
  where web_order_mails.status = 'hata';   -- gönderilmiş kayıt değişmez
end $$;

revoke all on function public.web_order_mail_due(integer) from public, anon, authenticated;
revoke all on function public.web_order_mail_mark(uuid, text, boolean, text, text, boolean) from public, anon, authenticated;
grant execute on function public.web_order_mail_due(integer) to service_role;
grant execute on function public.web_order_mail_mark(uuid, text, boolean, text, text, boolean) to service_role;

insert into public.schema_migrations (num, file) values (214, '214_site_eposta.sql') on conflict (num) do nothing;
