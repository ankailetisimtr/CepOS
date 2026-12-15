-- 219 · İç fonksiyon yetkisi düzeltmesi
-- Sorun: 203'te _site_acc_fits (aksesuar bir telefon modeline uyar mı?) personele (authenticated) açık bırakıldı.
-- CepOS › Yönetim › Sistem durumu bunu "İç fonksiyonlar: personele açık" diye bildiriyor.
-- Çözüm: personel erişimi kaldırılır. Fonksiyonu kullananların hepsi (accessory_catalog_public,
-- site_packages_public) zaten yönetici yetkisiyle (security definer) çalıştığı için hiçbir davranış değişmez.

revoke execute on function public._site_acc_fits(uuid, text, text) from public, anon, authenticated;
grant execute on function public._site_acc_fits(uuid, text, text) to service_role;

insert into public.schema_migrations (num, file) values (219, '219_site_ic_fonksiyon_yetki.sql') on conflict (num) do nothing;
