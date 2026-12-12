# Yerel test veritabanı

Site eklemeleri canlıya uygulanmadan önce bu bilgisayarda, Docker içinde çalışan bir Supabase kopyasında denenir.

- Canlı şemanın yapısı (veri yok) `migrations/00000000000001_canli_temel.sql` dosyasına yerelde alınır. Bu dosya **depoya girmez** (`.gitignore`).
- Site eklemeleri `migrations/2xx_*.sql` dosyalarındadır.
- Testler: `supabase test db`
- Sıfırdan kurmak: `supabase db reset --local`

Canlıya uygulama yalnız sahibin onayıyla yapılır.
