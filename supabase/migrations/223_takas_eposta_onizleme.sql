-- 223 · E-posta Bildirimleri: "Takas Desteği kuponu" türünü tanıyan iki fonksiyon
-- em_sample (önizleme ve deneme gönderimi için örnek veri): takas_kupon yoktu, "Bilinmeyen bildirim türü" hatası veriyordu.
-- _em_defaults (tür listesi ve varsayılanlar): set_email_rules bu listede olmayan türü reddettiği için E-posta Bildirimleri
--   ayarları kaydedilemiyordu. takas_kupon varsayılan açık olarak eklendi.
-- Canlıdaki tanımlar (pg_get_functiondef) kopyalandı; yalnız takas_kupon eklendi.

CREATE OR REPLACE FUNCTION public._em_defaults()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select jsonb_build_object(
    'on', false,
    'from_name', 'Anka İletişim',
    'reply_to', '',
    'logo_url', 'https://sadakat.ankailetisimtr.com/mail-logo.png',
    'portal_url', 'https://sadakat.ankailetisimtr.com',
    'site_url', '', 'instagram', '', 'hours', '',
    'review_url', 'https://g.page/r/CRpV-NbgKngxEBM/review',   -- Google İşletme Profili "Yorum isteyin" bağlantısı
    'review_delay', 3, 'review_gap', 180,                       -- satıştan kaç gün sonra; aynı kişiye en az kaç gün arayla
    'survey_points', 50, 'survey_delay', 1, 'survey_gap', 90, 'survey_valid', 14,
    'kinds', jsonb_build_object('hosgeldin', true, 'fis', true, 'puan_hazir', true, 'puan_sure', true, 'odul', true,
                                'dogumgunu', true, 'servis_kabul', true, 'servis_hazir', true, 'garanti_bitis', true, 'rezervasyon', true,
                                'anket', true, 'yorum_istegi', true, 'cihaz_bulundu', false, 'yenileme', true, 'geri_kazan', true, 'fiyat_alarmi', true, 'fiyat_dustu', true, 'teklif_hatirlat', true, 'degerleme', true, 'servis_teklif', true, 'servis_hatirlat', true, 'iade', true, 'hediye_ceki', true, 'takas_kupon', true, 'sahip_ozet', true),
    'texts', '{}'::jsonb)
$function$;

CREATE OR REPLACE FUNCTION public.em_sample(p_uid uuid, p_kind text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r jsonb := _ly_rules(); v_ad text; v_sale uuid; d jsonb;
begin
  if not em_user_ok(p_uid, 'view_email|manage_email') then raise exception 'Yetkiniz yok'; end if;
  select split_part(trim(full_name), ' ', 1) into v_ad from profiles where id = p_uid;
  v_ad := coalesce(nullif(v_ad, ''), 'Ayşe');
  d := case p_kind
    when 'hosgeldin' then jsonb_build_object('avail', 0, 'pending', 0, 'stamps', 0, 'birth_set', false, 'phone', '0532 *** ** 33', 'joined_at', now(), 'ly', _em_ly())
    when 'fis' then null
    when 'puan_hazir' then jsonb_build_object('points', 240, 'avail', 315, 'portal_on', true)
    when 'puan_sure' then jsonb_build_object('points', 120, 'expires_at', now() + interval '30 days', 'avail', 315, 'portal_on', true)
    when 'odul' then jsonb_build_object('at', 10, 'type', 'hediye', 'value', 0, 'items', jsonb_build_array('Temperli Cam'), 'avail_at', now() + interval '15 days', 'size', 10, 'avail', 120, 'portal_on', true)
    when 'dogumgunu' then jsonb_build_object('points', _ly_n(r, 'birthday')::int, 'expires_at', now() + make_interval(days => greatest(_ly_n(r, 'birthday_valid_days')::int, 1)),
                                             'valid_days', _ly_n(r, 'birthday_valid_days'), 'avail', _ly_n(r, 'birthday')::int + 80, 'portal_on', true)
    when 'servis_kabul' then jsonb_build_object('ticket', 'SV-001234', 'device', 'iPhone 13 128 GB', 'imei', '356789104512345', 'issue', 'Ekran kırık, dokunmatik çalışmıyor',
                                                'received_at', now(), 'promised_date', local_date(now()) + 2, 'estimate', 3500, 'request_type', 'tamir', 'kind', 'telefon')
    when 'servis_hazir' then jsonb_build_object('ticket', 'SV-001234', 'device', 'iPhone 13 128 GB', 'imei', '356789104512345', 'work_done', 'Orijinal ekran değişimi yapıldı, testleri tamamlandı',
                                                'price', 3500, 'warranty_days', 90, 'request_type', 'tamir', 'kind', 'telefon')
    when 'garanti_bitis' then jsonb_build_object('cert_no', 'GB-000123', 'model', 'iPhone 12 128 GB', 'imei', '356789104512345', 'end_date', local_date(now()) + 30, 'months', 6)
    when 'rezervasyon' then jsonb_build_object('res_no', 'RZ-000045', 'model', 'iPhone 14 Pro 256 GB', 'sub', 'Yenilenmiş', 'price', 42500, 'hold_until', now() + interval '24 hours', 'pref', 'whatsapp', 'phone', '0532 *** ** 33')
    when 'anket' then jsonb_build_object('token', '00000000-0000-0000-0000-000000000000', 'points', (_em_rules() ->> 'survey_points')::int, 'sale_no', 'ST-000101',
                                         'sold_at', now() - interval '1 day', 'expires_at', now() + make_interval(days => (_em_rules() ->> 'survey_valid')::int))
    when 'yorum_istegi' then jsonb_build_object('sale_no', 'ST-000101', 'sold_at', now() - interval '3 days', 'review_url', _em_rules() ->> 'review_url')
    when 'cihaz_bulundu' then jsonb_build_object('order_no', 'SP-00042', 'asked', 'iPhone 15', 'asked_gb', 128, 'asked_color', 'Siyah', 'model', 'iPhone 15 128GB',
                                                 'sub', 'Yenilenmiş (AF)', 'cat', 'Akıllı Telefon', 'gb', 128, 'color', 'Siyah', 'battery', 92, 'warranty', 'Mağaza Garantili', 'price', 34900,
                                                 'link', nullif(rtrim(coalesce(_ctl_rules() ->> 'url', ''), '/'), '') || '#c/ornek', 'whatsapp', _ctl_rules() ->> 'whatsapp')
    when 'yenileme' then jsonb_build_object('model', 'iPhone 13 128GB', 'months', 18, 'sold_on', local_date(now()) - 548, 'sale_no', 'ST-000245',
                                             'whatsapp', _ctl_rules() ->> 'whatsapp', 'catalog', nullif(_ctl_rules() ->> 'url', ''), 'points', 320)
    when 'geri_kazan' then jsonb_build_object('avail', 420, 'pending', 0, 'last', local_date(now()) - 183, 'days', 183, 'never', false, 'stamps', 4, 'size', 10, 'stamp_on', true,
                                               'next', jsonb_build_object('at', 5, 'type', 'yuzde', 'value', 50, 'items', '[]'::jsonb), 'exp_points', 120, 'exp_at', now() + interval '40 days',
                                               'min_use', 50, 'portal_on', true, 'catalog', nullif(_ctl_rules() ->> 'url', ''))
    when 'fiyat_alarmi' then jsonb_build_object('model', 'iPhone 13 128 GB', 'sub', '2.El', 'price', 24500, 'target', 22000,
                                                 'link', nullif(split_part(coalesce(_ctl_rules() ->> 'url', ''), '#', 1), '') , 'cancel_url', nullif(split_part(coalesce(_ctl_rules() ->> 'url', ''), '#', 1), '') || '#fa/ornek', 'ad', 'Ayşe')
    when 'fiyat_dustu' then jsonb_build_object('model', 'iPhone 13 128 GB', 'sub', '2.El', 'old', 24500, 'new', 22900, 'pct', 6.5, 'deal', true, 'gb', 128, 'battery', 88,
                                                'link', nullif(split_part(coalesce(_ctl_rules() ->> 'url', ''), '#', 1), ''), 'reserve', true,
                                                'cancel_url', nullif(split_part(coalesce(_ctl_rules() ->> 'url', ''), '#', 1), '') || '#fa/ornek', 'ad', 'Ayşe')
    when 'teklif_hatirlat' then jsonb_build_object('ad', 'Ayşe', 'quote_no', 'TK-00007', 'kind', 'takas', 'valid_until', local_date(now()) + 1, 'total', 18500,
                                                    'created_at', now() - interval '4 days', 'staff', 'Emre',
                                                    'items', jsonb_build_array(jsonb_build_object('side', 'satis', 'desc', 'iPhone 15 128 GB', 'qty', 1, 'amount', 42000),
                                                                               jsonb_build_object('side', 'alis', 'desc', 'iPhone 12 128 GB (takas)', 'qty', 1, 'amount', 23500)),
                                                    'whatsapp', (select value from app_settings where key = 'shop_phone'))
    when 'degerleme' then jsonb_build_object('ad', 'Ayşe', 'req_no', 'DG-00012', 'model', 'iPhone 13', 'gb', 128, 'est_low', 14000, 'est_high', 16500,
      'visit_date', local_date(now()) + 1, 'visit_slot', '13:00 - 17:00', 'pref', 'whatsapp', 'changed', false,
      'answers', '{"screen":"cizik","body":"8","battery":"iyi","faceid":"evet","camera":"saglam","other":"yok","repair":"hayir","box":"var"}'::jsonb,
      'terms', 'Gösterilen tutar tahmini bir aralıktır; kesin fiyat mağazadaki kontrolden sonra belirlenir.', 'phone', '5321112233',
      'whatsapp', (select value from app_settings where key = 'shop_phone'))
    when 'servis_teklif' then jsonb_build_object('ad', 'Ayşe', 'ticket', 'SRV-00042', 'device', 'Apple iPhone 13 128 GB', 'imei', '356789012345678',
      'issue', 'Ekran kırık, dokunmatik çalışmıyor', 'received_at', now() - interval '1 day', 'amount', 3200, 'valid_until', local_date(now()) + 3,
      'quote_note', 'Orijinal ekran parçası ve işçilik dahildir.', 'track_url', 'https://cepos.ankailetisimtr.com/katalog.html#s/00000000-0000-0000-0000-000000000000')
    when 'servis_hatirlat' then jsonb_build_object('ad', 'Ayşe', 'ticket', 'SRV-00042', 'device', 'Apple iPhone 13 128 GB', 'work_done', 'Ekran değişimi',
      'price', 3200, 'warranty_days', 90, 'days', 3, 'ready_at', now() - interval '3 days',
      'track_url', 'https://cepos.ankailetisimtr.com/katalog.html#s/00000000-0000-0000-0000-000000000000')
    when 'iade' then jsonb_build_object('ad', 'Ayşe', 'sale_no', 'S-000123', 'sold_at', now() - interval '5 days', 'returned_at', now(), 'status', 'kismi_iade',
      'lines', '[{"name":"Kılıf iPhone 15","detail":null,"qty":1,"amount":450,"method":"nakit","reason":"begenmedi"}]'::jsonb, 'total', 450)
    when 'hediye_ceki' then jsonb_build_object('ad', 'Ayşe', 'card_no', 'HC-000012', 'code_last', '4821', 'amount', 1000, 'gift', false, 'balance', 1000,
      'expires_on', local_date(now()) + 730, 'note', 'Doğum günü hediyesi')
    when 'sahip_ozet' then jsonb_build_object('period', 'hafta', 'from', local_date(now()) - 7, 'to', local_date(now()) - 1, 'sales_n', 42, 'revenue', 186500,
      'prev_revenue', 164200, 'prev_sales_n', 38, 'returns', 2400,
      'profit', jsonb_build_object('revenue', 186500, 'sales_profit', 41200, 'costs', 18700, 'net', 22500),
      'top', '[{"name":"iPhone 13 128 GB 2.El","qty":3,"ciro":96000},{"name":"5D Temperli Cam","qty":28,"ciro":14000},{"name":"Kılıf iPhone 15","qty":19,"ciro":9500}]'::jsonb,
      'services_new', 9, 'services_done', 7, 'open_services', 5, 'ready_services', 2, 'low_stock', 4, 'aging', 3,
      'pending_expenses', jsonb_build_object('n', 2, 'amount', 6500), 'new_customers', 11)
    when 'takas_kupon' then jsonb_build_object('ad', 'Ayşe', 'code', 'TAKAS-7K4P2M', 'amount', coalesce(nullif((_tk_rules() ->> 'amount')::numeric, 0), 1000),  -- 223
      'expires_on', case when (_tk_rules() ->> 'valid_days')::int > 0 then local_date(now()) + (_tk_rules() ->> 'valid_days')::int end)
    else null end;
  if p_kind = 'fis' then
    select id into v_sale from sales where status <> 'iptal' order by sold_at desc limit 1;
    d := case when v_sale is not null then _em_fis_data(v_sale) end;
    if d is null then
      d := jsonb_build_object('sale_no', 'ST-000101', 'sold_at', now(), 'status', 'tamam', 'staff', v_ad,
        'lines', jsonb_build_array(jsonb_build_object('name', 'iPhone 13 128 GB', 'detail', 'Yenilenmiş · IMEI 356789104512345 · Mağaza Garantili 6 ay', 'qty', 1, 'unit', 24500, 'amount', 24500),
                                   jsonb_build_object('name', 'Temperli Cam', 'qty', 2, 'unit', 250, 'amount', 500)),
        'subtotal', 25000, 'save', 750, 'total', 24250, 'trades', '[]'::jsonb, 'rest', 0,
        'pays', jsonb_build_array(jsonb_build_object('method', 'pos', 'amount', 24250)),
        'loyalty', jsonb_build_object('earned', 245, 'spent', 0, 'balance', 315, 'stamp', true, 'wait_days', _ly_n(r, 'wait_days'), 'stamps', 4, 'size', _ly_n(r, 'stamp_size')),
        'warranties', '[]'::jsonb, 'receipt_note', (select value from app_settings where key = 'receipt_note'));
    end if;
  end if;
  if d is null then raise exception 'Bilinmeyen bildirim türü'; end if;
  return jsonb_build_object('rules', _em_rules(), 'shop', _em_shop(), 'data', d || jsonb_build_object('ad', v_ad),
                            'to', (select email from auth.users where id = p_uid));
end $function$;

insert into public.schema_migrations (num, file) values (223, '223_takas_eposta_onizleme.sql') on conflict (num) do nothing;
