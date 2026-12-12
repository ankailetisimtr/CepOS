# CepOS değişiklik günlüğü

Her değişiklikte: tarih, ne eklendi, neden, neyi etkiler. Sade Türkçe.

## 12.12.2026 — Site başlangıç ayarları (207), yalnız yazıldı ve test edildi

- **Ne:** "Kargo ücreti (site)" hizmet ürünü; site puanı için kargo payı 3 gün.
- **Neden:** Sahip kararları: kargo ücreti fişe bir hizmet ürünüyle girsin; site puanı 14 + 3 = 17 gün sonra kullanılabilsin; PayTR parası ayrı "aktarım bekleyen" kasa hesabında dursun.
- **Neyi etkiler:** Canlıya **henüz uygulanmadı**. Uygulanınca aksesuar listesinde "Kargo ücreti (site)" adlı bir hizmet ürünü görünür; silinmemeli.

## 12.12.2026 — Sipariş → satış köprüsü (206), yalnız yazıldı ve test edildi

- **Ne:** Ödenen site siparişini CepOS satışına çeviren köprü; site ayarları tablosu; siteden gelen müşteriyi telefonla eşleme; kasaya "PayTR (aktarım bekleyen)" hesabı. 32 yeni test.
- **Neden:** Site satışları stok, kâr, prim, garanti ve sadakat puanında mağaza satışıyla aynı sayılsın.
- **Neyi etkiler:** Canlıya **henüz uygulanmadı**. Uygulanınca Kasa'da yeni bir "PayTR (aktarım bekleyen)" hesabı görünür. Mevcut fonksiyonlar değişmez; köprü onları aynen çağırır.
- **Düzeltme:** Site paket okuması (204), paket uygunluğu ve indirim hesabında artık kasadaki fonksiyonların aynısını kullanıyor.

## 12.12.2026 — Site eklemeleri (201–205), yalnız yazıldı ve test edildi

- **Ne:** Web sitesi için 5 migration dosyası: site siparişleri, satış kanalı, `paytr` ödeme türü, süreli stok ayırma, aksesuar–model uyumu ve aksesuar kataloğu, site paketleri, site içerikleri ve SSS. Ayrıca yerel test ortamı (`supabase/config.toml`) ve 34 test.
- **Neden:** Sitenin CepOS verisiyle çalışabilmesi (bkz. `docs/cepos-site-harita.md`).
- **Neyi etkiler:** Canlı veritabanına **henüz uygulanmadı**. Uygulanınca mevcut yapıda yalnız 3 şey değişir, hepsi ekleme:
  1. Satışa `channel` (varsayılan `magaza`) ve `web_order_id` sütunları,
  2. Ödeme türlerine `paytr`,
  3. Koruma paketlerine `channel` (varsayılan `magaza`).
  Mevcut ekranlar, satışlar ve raporlar aynı çalışır (testle doğrulandı).
- **Not:** Garantinin IMEI mağazaya geçince kapanması kuralı CepOS'ta zaten vardı; ek gerekmedi.

## 12.12.2026 — Site entegrasyon haritası

- **Ne:** `docs/cepos-site-harita.md` eklendi. Yeni web sitesinin CepOS'ta neyi kullanacağını, neyi ekleyeceğini ve neye dokunmayacağını anlatır.
- **Neden:** Site çalışmasına başlamadan önce CepOS'un hangi parçalarının etkileneceğini netleştirmek.
- **Neyi etkiler:** Hiçbir şeyi. Yalnız belge; veritabanı ve uygulama değişmedi.
