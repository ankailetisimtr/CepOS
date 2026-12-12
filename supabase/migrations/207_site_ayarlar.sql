-- 207 · Site başlangıç ayarları (sahip kararları, 12.12.2026)
--   * Kargo ücreti: CepOS'ta "Kargo ücreti (site)" hizmet ürünü açılır; 500 ₺ altı site siparişlerinde
--     kargo ücreti fişe bu ürünle girer. Hizmet ürünü stok tutmaz; fiyatı her siparişte siteden gelir.
--   * Site puanı bekleme: 14 gün (cayma) + 3 gün kargo payı = en erken 17 gün sonra kullanılabilir.
--   * PayTR kart ödemeleri Kasa'daki "PayTR (aktarım bekleyen)" hesabında durur (hesap 206'da açıldı).
-- Var olan ayar ve ürünlere dokunmaz; tekrar çalıştırılırsa bir şey değiştirmez.

do $$
declare v_id uuid;
begin
  if not exists (select 1 from site_settings where key = 'kargo_hizmet_id') then
    insert into accessories (name, category, sale_price, is_service, price_open, vat_rate, notes)
    values ('Kargo ücreti (site)', 'Hizmet', 0, true, true, 20, 'Web sitesi siparişlerindeki kargo ücreti. Site otomatik kullanır; silmeyin.')
    returning id into v_id;
    insert into site_settings (key, value) values ('kargo_hizmet_id', to_jsonb(v_id::text));
  end if;
end $$;

insert into public.site_settings (key, value) values ('puan_kargo_payi_gun', '3') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (207, '207_site_ayarlar.sql') on conflict (num) do nothing;
