-- 210 · CepOS "Web Sitesi" bölümü, 2. parça: içerik, kategori, SSS ve aksesuar kataloğu ekranları  (E11)
-- Yalnız ekleme: yeni izin kuralları ve bölüm işareti. Mevcut kurallar değişmez.

-- Site içeriğini yöneten (manage_site), aksesuar katalog bilgisini de düzenleyebilsin.
-- (203'teki manage_accessories kuralları aynen durur; Postgres izin kurallarından biri yeterlidir.)
drop policy if exists accessory_catalog_site on public.accessory_catalog;
create policy accessory_catalog_site on public.accessory_catalog for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));
drop policy if exists accessory_models_site on public.accessory_models;
create policy accessory_models_site on public.accessory_models for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));
drop policy if exists accessory_catalog_photos_site on public.accessory_catalog_photos;
create policy accessory_catalog_photos_site on public.accessory_catalog_photos for all to authenticated
  using (is_active_user() and has_perm('manage_site')) with check (is_active_user() and has_perm('manage_site'));

-- Aksesuar fotoğrafları: mevcut katalog fotoğraf alanında (anka-katalog) yalnız "aksesuar/" klasörü.
-- Cihaz kataloğunun kuralları (manage_catalog) aynen durur.
insert into storage.buckets (id, name, public) values ('anka-katalog', 'anka-katalog', true) on conflict (id) do nothing;
drop policy if exists anka_katalog_aks_ins on storage.objects;
drop policy if exists anka_katalog_aks_upd on storage.objects;
drop policy if exists anka_katalog_aks_del on storage.objects;
create policy anka_katalog_aks_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'anka-katalog' and name like 'aksesuar/%' and is_active_user() and (has_perm('manage_site') or has_perm('manage_accessories')));
create policy anka_katalog_aks_upd on storage.objects for update to authenticated
  using (bucket_id = 'anka-katalog' and name like 'aksesuar/%' and is_active_user() and (has_perm('manage_site') or has_perm('manage_accessories')));
create policy anka_katalog_aks_del on storage.objects for delete to authenticated
  using (bucket_id = 'anka-katalog' and name like 'aksesuar/%' and is_active_user() and (has_perm('manage_site') or has_perm('manage_accessories')));

-- CepOS ekranı bu işaretle içerik bölümlerini gösterir
insert into public.app_settings (key, value) values ('site_icerik_v', '1') on conflict (key) do nothing;

insert into public.schema_migrations (num, file) values (210, '210_site_icerik_ekranlari.sql') on conflict (num) do nothing;
