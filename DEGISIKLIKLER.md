# CepOS değişiklik günlüğü

Her değişiklikte: tarih, ne eklendi, neden, neyi etkiler. Sade Türkçe.

## 16.12.2026 — Düzeltme: Takas Desteği e-postası önizleme, deneme ve ayar kaydı (223)

- **Ne:** E-posta Bildirimleri'nde "Takas Desteği kuponu" için **Önizle** ve **Deneme gönder** "Bilinmeyen bildirim türü" hatası veriyordu; ayrıca e-posta ayarları kaydedilirken yeni tür tanınmadığı için kayıt reddedilecekti. Örnek veri ve tür listesine `takas_kupon` eklendi (varsayılan açık).
- **Neyi etkiler:** `em_sample` ve `_em_defaults` canlıdaki hâlinden kopyalanıp yalnız yeni tür eklendi. Diğer e-posta türleri değişmez. Testler: 4 yeni test; toplam 361, hepsi geçti.

## 16.12.2026 — Düzeltme: Kampanyalar ekranı açılmıyordu

- **Ne:** Takas Desteği eklenirken hediye çeki kampanyasını bulan satır (`hcCamp`) yanlışlıkla silinmişti; Kampanyalar ekranı açılmıyor, hediye çeki kullanılan yerler hata veriyordu. Satır geri kondu.
- **Neyi etkiler:** Yalnız ekran (index.html). Veritabanı değişmedi.

## 16.12.2026 — Takas Desteği Kampanyası: otomatik kupon, e-posta, mağazada ve sitede kullanım (222)

- **Ne:**
  - Kampanyalar'a **Takas Desteği Kampanyası** eklendi: indirim tutarı (başlangıç 1.000 ₺), isteğe bağlı geçerlilik süresi (boş = süresiz), aç/kapa; kupon listesi (kullanılabilir, sitede ayrıldı, kullanıldı, süresi doldu, iptal), elle kupon ve iptal (yalnız sahip).
  - Cihazını Sat talebi **"Cihaz alındı"** olarak kapatılınca müşteriye kendiliğinden kupon (TAKAS-XXXXXX) üretilir; talepte e-posta varsa **"Takas Desteği kuponu"** e-postası gider (E-posta Bildirimleri'nden kapatılabilir).
  - **Satış ekranı:** "Takas" düğmesiyle kod girilir, indirim seçilen telefonun satırına yazılır; kupon satışla birlikte "kullanıldı" olur. Satış iptal edilirse kupon geri açılır. İndirim yetkisi olmayan personel kuponla birlikte başka elle indirim giremez.
  - **Site:** ödeme sayfasındaki indirim kodu alanı Takas Desteği kuponunu da tanır; indirim yalnız telefon tutarına uygulanır. Kupon siparişe ayrılır; sipariş iptal olursa ya da ödeme süresi dolarsa geri açılır, satışa çevrilince kullanıldı olur. Sitedeki Takas Desteği kutusu tutarı kampanyadan okur.
  - "eposta" Edge Function kodu depoya alındı (canlıdaki 2026.12.11 sürümü, ayrı kayıtta olduğu gibi), üzerine `takas_kupon` şablonu eklendi (sürüm 2026.12.16).
- **Neden:** Sahip kararı: Cihazını Sat ile telefonunu satan müşteriye yeni telefonunda kullanacağı indirim kuponu.
- **Neyi etkiler:** Yeni tablo `trade_coupons` ve yeni fonksiyonlar. Kampanya türü ve e-posta türü kısıtları yeni türle genişletildi. Sitenin kendi sipariş fonksiyonları (`web_order_create`, `_web_order_to_sale`) takas kuponu satırlarıyla güncellendi; indirim kodu akışı aynen sürer. Mevcut satış fonksiyonları değişmedi (kupon satışı saran yeni `takas_sale` fonksiyonuyla yapılır). Testler: 1 yeni test dosyası (42 test); toplam 357, hepsi geçti.

## 16.12.2026 — Mağaza primi site satışlarını saymaz; analizlerde Web Sitesi satırı gizlendi (221)

- **Ne:**
  - Prim hesabında "mağazanın aksesuar cirosu" (aylık mağaza aksesuar ciro hedefi primi, mağaza günlük/aylık aksesuar hedefi primleri, kapsamı "mağazanın tüm satışları" olan aksesuar ciro payı) artık web sitesi satışlarını saymaz (sahip kararı, 16.12.2026). Primler ekranında "web sitesi hariç" yazar. Personelin kendi cirosu değişmez.
  - Satış analizlerindeki personele göre tablolarda Web Sitesi satırı gösterilmez (sahip kararı): özel indirim, iade (satan personele göre), cihaz yanı aksesuar, teklif raporu, kampanya/paket/hediye çeki özetlerindeki personel listeleri, Kayıp Önleme personel karşılaştırması. Toplam kutuları değişmez.
- **Neden:** Mağaza hedefi (220) gibi mağaza primi de yalnız mağaza satışına bakmalı; Web Sitesi bir çalışan değil.
- **Neyi etkiler:** Yalnız `_prim_acc_ciro` fonksiyonunun mağaza (kişi verilmeyen) hâli. Kapatılmış prim ayları değişmez; açık ay yeniden hesaplanır. Testler: 1 yeni test dosyası (4 test); toplam 315, hepsi geçti.

## 16.12.2026 — Web Sitesi hesabı personel raporlarından ayrıldı, Web Sitesi › Rapor (220)

- **Ne:**
  - Site satışlarının yazıldığı "Web Sitesi" kullanıcısı artık bir **sistem hesabı**. Ekip performansı, Ekip hedefleri, Personel listesi, karne, çalışma günleri, prim, hakediş/maaş hazırlığı, eğitim hedef kitlesi ve "eklenen kullanıcı giriş yapmadı" bildiriminde görünmez. Yönetim › Kullanıcılar'da "Sistem hesabı · Web Sitesi" etiketiyle durur (silinmemeli; site satışları bu hesap adına yazılır).
  - Sistem hesabı, Web Sitesi › Ayarlar'daki "Web Sitesi personeli" seçiminden kendiliğinden belirlenir; personel değiştiremez.
  - **Mağaza hedefi** (sahip kararı, 16.12.2026) yalnız mağaza satışlarıyla hesaplanır; site satışları sayılmaz. Panelde ve Hedefler'de "web sitesi hariç" yazar. Hedef tamamlandı ve ay ortası hedef bildirimleri de aynı hesabı kullanır.
  - Yeni **Web Sitesi › Rapor** sekmesi (Rapor merkezinde de "Web Sitesi Raporu"): seçilen tarih aralığında gerçekleşen sipariş, ciro, ortalama sepet, ödeme bekleyen, iptal (süresi dolanlar ayrıca), iade, kullanılan puan, indirim kodu indirimi, alınan kargo ücreti; ödeme yöntemi ve teslim şekli dağılımı; en çok satanlar; indirim kodları.
  - **Satış Raporu**'nda ciro "Mağaza · Web sitesi · Toplam" olarak ayrıca gösterilir.
- **Neden:** Web Sitesi hesabı personel raporlarında gerçek bir çalışan gibi görünüyordu; site satışları ayrı raporlanmak isteniyor.
- **Neyi etkiler:** 14 rapor/liste fonksiyonu canlıdaki son hâllerinden kopyalanıp yalnız sistem hesabı süzgeci ve mağaza hedefi satırları eklendi. Gerçek çalışanların sonuçları değişmez. Mağaza toplam cirosu, gün sonu ve diğer satış raporları değişmez (site satışları dahil). Prim kurallarındaki "mağaza aksesuar ciro hedefi" primi şimdilik eskisi gibi tüm satışlara bakar (sahibe soruldu). Testler: 1 yeni test dosyası (28 test); toplam 311, hepsi geçti.

## 16.12.2026 — Sistem durumu uyarıları düzeltildi (219)

- **Ne:**
  - Web sitesinin aksesuar uyumluluk yardımcısı (`_site_acc_fits`) personel hesaplarına kapatıldı (219). Bunu kullanan katalog ve paket listeleri eskisi gibi çalışır.
  - Yönetim › Sistem durumu artık web sitesi SQL dosyalarını (201–219) tanıyor: "Uygulamadan yeni SQL dosyası kurulu" uyarısı yerine "Web sitesi SQL dosyaları: kurulu / toplam" satırı çıkar; eksik varsa sarı uyarı verir.
  - `sadakat` Edge Function için beklenen sürüm 2026.12.12'ye güncellendi (site işlemleri eklenmiş sürüm; 12.12.2026'da yayınlandı).
- **Neden:** Son site güncellemelerinden sonra Sistem durumu 1 sorun, 2 uyarı gösteriyordu; üçü de denetim ekranının yeni site eklemelerini tanımamasından ya da 203'teki bir yetki ayarından kaynaklanıyordu.
- **Neyi etkiler:** Yalnız Sistem durumu ekranı ve bir iç fonksiyonun yetkisi. Mağaza akışları değişmez. Testler: 1 yeni test dosyası (4 test); katalog testi yerel veritabanındaki eski kayıtlardan etkilenmeyecek şekilde düzeltildi. Toplam 283, hepsi geçti.

## 15.12.2026 — Ana sayfa slaytı: görsel slayt ve 3D telefon seçimi

- **Ne:** Web Sitesi › Ana sayfa slaytında "Bağlantı" listesine üçüncü seçenek eklendi: "Bir sayfa (görsel slayt)". Bu seçenekte bir cihaz değil, sitedeki bir sayfa seçilir (Yenilenmiş, Sıfır, 2. El Telefonlar, Aksesuarlar, Kaplamalar). Her slayta ayrıca "Vitrindeki 3D telefon" seçimi eklendi (Otomatik ya da hazır 3D modellerden biri). Slayt listesinde görsel slaytın sayfası ve seçilen 3D telefon yazar.
- **Neden:** Stokta olmayan telefonları ana sayfada yalnız tanıtım amacıyla göstermek. Görsel slaytta fiyat ve stok gösterilmez; düğme seçilen sayfaya gider.
- **Neyi etkiler:** Yalnız slayt penceresi. Var olan cihaz ve kategori slaytları eskisi gibi çalışır; 3D seçimi "Otomatik" kalırsa davranış değişmez. Veritabanı değişmedi (slaytlar yine `site_content.ana_slaytlar` içinde; iki yeni alan: `page`, `model`).

## 15.12.2026 — Aksesuar kataloğu: fotoğrafsız varyantlar toplu yayına alınmaz

- **Ne:** Bir ana ürünün ayarlarını tüm varyantlarına uygularken ikinci bir kutu çıkar: "fotoğrafı olmayanları yayına alma" (fotoğraflı ve fotoğrafsız varyant sayısıyla). Kutu işaretli gelir. İşaretliyken açıklama, maddeler, sıra ve "tüm telefonlara uyar" yine bütün varyantlara yazılır, ama yalnız fotoğrafı olan varyantlar yayına alınır. Kayıttan sonra kaç varyantın yayında olduğu ve kaç fotoğrafsız varyantın yayına alınmadığı yazılır.
- **Neden:** Kaplamanın 150 seçeneğinin bir kısmının fotoğrafı yok; bunların sitede görünmesi istenmiyor.
- **Neyi etkiler:** Yalnız Web Sitesi › Aksesuar kataloğundaki toplu kayıt. Kutu kaldırılırsa eskisi gibi hepsi yayına alınır. Veritabanı değişmedi.

## 14.12.2026 — Kaplama: çok seçenekli ve stoksuz varyant, telefon modelleri (218)

- **Ne:**
  - Ana ürüne "seçenek adları" (ör. Doku, Desen, Renk) ve "stoksuz ürün" ayarı eklendi. Seçenek adı olan üründe varyant eklerken her seçenek ayrı kutuda sorulur. Stoksuz üründe varyantların stoğu tutulmaz.
  - Web Sitesi bölümüne "Telefon modelleri" ekranı eklendi (sitedeki model bulucunun listesi).
  - Site siparişinde kaplama satırının altında "Kesim modeli" görünür.
  - Aksesuar kataloğunda ayarları bir ana ürünün tüm varyantlarına tek seferde uygulama seçeneği eklendi.
- **Neden:** Premium Dokulu Telefon Kaplaması üç seçenekli (doku, desen, renk), siparişe göre kesiliyor ve her telefon modeline yapılıyor.
- **Neyi etkiler:** Yalnız seçenek adı ya da stoksuz ayarı açılan ürünler. Diğer ürünler, satış, stok ve raporlar eskisi gibi çalışır. Migration 218 sahibin onayıyla kurulur.

## 14.12.2026 — Aksesuarlar: "Kategorisiz" filtresi

- **Ne:** Aksesuarlar ekranındaki kategori listesine "Kategorisiz (sayı)" seçeneği eklendi; yalnız kategorisi boş ürünleri gösterir. Arama kutusuyla birlikte çalışır; aramaya "kategorisiz" yazmak da aynı ürünleri bulur.
- **Neden:** Toplu aksesuar aktarımında kategorisi belirlenemeyen ürünler boş bırakıldı; bunları bulup düzeltmek kolaylaşsın.
- **Neyi etkiler:** Yalnız Aksesuarlar listesinin görünümü. Veritabanı değişmedi.

## 14.12.2026 — Yeni Supabase API anahtarlarına geçiş planı

- **Ne:**
  - Site yeni `sb_publishable_…` / `sb_secret_…` anahtarlarına geçti.
  - CepOS'un da geçmesi için yapılacaklar `docs/cepos-site-harita.md` dosyasına yazıldı ("Yeni Supabase API anahtarlarına geçiş" bölümü). Kod değişmedi.
- **Neden:** Supabase'in eski anon/service_role anahtarları 2027 başında kalkıyor.
- **Neyi etkiler:** Şimdilik hiçbir şeyi. Eski anahtarlar kapatılmadan önce CepOS ekranları, Edge Function'lar ve veritabanı webhook'ları yeni anahtarlara geçirilmelidir.

## 13.12.2026 — Site oturum kontrolü düzeltmesi (217)

- **Ne:**
  - Sitedeki hesap işlemleri (hesap bilgisi, güncelleme, siparişlerim, portal oturumu, puan kodu, puan ayırma) oturumu artık her zaman önce kontrol ediyor.
  - Yeni yardımcı işlem: `_site_hesap`.
  - 7 yeni test (toplam 258, hepsi geçti). Siparişlerim testi, gereken sadakat kampanyasını artık kendi oluşturuyor.
- **Neden:** Canlı kurulumdan sonraki kontrolde bulundu. Sitede hiç hesap yokken geçersiz oturum, hata yerine boş bilgi döndürüyordu. Hiçbir veri açığa çıkmıyordu.
- **Neyi etkiler:** Yalnız site işlemleri (208 ve 215'te eklenenler). CepOS'un mevcut ekranları ve fonksiyonları değişmez. Canlıya sahibin onayıyla kurulur.

## 13.12.2026 — Site eklemeleri (201–216) canlıya kuruldu

- **Ne:**
  - 201–216 numaralı site eklemeleri canlı veritabanına tek işlemde kuruldu (sahibin onayıyla).
  - `sadakat` Edge Function'ın site işlemlerini içeren sürümü (2026.12.12) yüklendi.
  - Kurulumdan önce: canlı yapı depodakiyle karşılaştırıldı. Eklenen fonksiyonların hiçbiri canlıda yoktu. Mevcut tablolarda yalnız iki izin listesi genişledi: ödeme yöntemine `paytr`, SMS kodu türlerine `site` ve `site_puan`. Aynı dosya, canlının kopyası olan yerel veritabanında önce denendi.
  - Kurulumdan sonra: canlı yapı, testlerin çalıştığı yerel yapıyla birebir aynı. Mevcut fonksiyonların hiçbiri değişmedi.
  - Canlıdaki `sadakat` kodu, yüklemeden önce depodaki temel sürümle karşılaştırıldı; anlam olarak aynıydı.
- **Neden:** Yeni sitenin ürün, fiyat ve mağaza bilgisini gösterebilmesi ve PayTR yeni mağaza başvurusu (sahip kararı, 13.12.2026).
- **Neyi etkiler:**
  - CepOS'ta "Web Sitesi" bölümü görünür hale gelir.
  - Aksesuar listesinde "Kargo ücreti (site)" hizmet ürünü görünür; silinmemeli.
  - Kasa'da "PayTR (aktarım bekleyen)" hesabı görünür.
  - Site, sipariş almaya 1 Ocak'a kadar kapalıdır.
  - Aşağıdaki maddelerde "henüz uygulanmadı" yazanlar artık canlıdadır.
- **Sahibin yapacakları:** Web Sitesi › Ayarlar'dan Web Sitesi personelini seçmek. Ayrıca havale hesabı, kargo ve koli ölçüsü, içerik ve sitede gösterilecek ürünler girilmeli.

## 13.12.2026 — Sitede Cihazını Sat (216)

- **Ne:**
  - Değerleme taleplerine dört yeni alan: talebin geldiği yer (site), teslim yolu (mağaza / kargo), ödeme tercihi (nakit-IBAN / takas) ve takas bonusu.
  - Sitenin değerleme bilgisini okuyacağı ve talep açacağı iki yeni işlem.
  - Ekran: Web Sitesi › Ayarlar'da yeni "Cihazını Sat" kartı (takas bonusu, kargo ile gönderim, kargo talimatı); Takas talepleri listesinde siteden gelen taleplere etiketler.
  - 17 yeni test (toplam 251, hepsi geçti). Akış bu bilgisayarda site ve test veritabanıyla uçtan uca denendi.
- **Neden:** Sitede Cihazını Sat (sahip kararı, 13.12.2026): mağazaya getirme ya da ücretsiz kargoyla gönderme; nakit ya da takas (bonus oranı ayardan).
- **Neyi etkiler:** Katalogdaki online değerleme formu ve mevcut işlemler aynen çalışır. Kargo ile gelen talepte randevu yoktur; 7 gün içinde kapanmazsa diğer talepler gibi kendiliğinden düşer. Ekran eklemeleri 216 canlıya uygulanınca görünür.

## 13.12.2026 — Sitede Hesabım (215)

- **Ne:** Sitenin Hesabım sayfası için iki yeni fonksiyon: müşterinin site siparişlerini listeleyen `site_orders` ve oturum açıkken sadakat programına katılan müşteriye aynı oturumla puan/fiş ekranını açan `site_portal_session`. 10 yeni test (toplam 234, hepsi geçti).
- **Neden:** Sitede SMS ile giriş ve Hesabım (puan, kasa kodu, damga kartı, garantiler, siparişler, mağaza fişleri, izinler). Mevcut sadakat portalı işlemleri aynen kullanılır.
- **Neyi etkiler:** Yalnız site. Mevcut tablolar, fonksiyonlar ve sadakat fonksiyonu değişmez. Ekran değişikliği yok. 208 ile birlikte canlıya uygulanır.

## 13.12.2026 — Site sipariş e-postaları kaydı (214)

- **Ne:** Hangi site siparişine hangi e-postanın (sipariş alındı, ödeme onaylandı, kargoda, teslim edildi, iptal) gittiğini tutan yeni tablo ve sitenin kullanacağı iki fonksiyon. 14 yeni test (toplam 224, hepsi geçti).
- **Neden:** Sipariş e-postaları (sahip kararı, 13.12.2026). E-postaları site, kendi Resend anahtarıyla gönderir; CepOS hangi e-postanın sırada olduğunu söyler ve sonucu kaydeder. Aynı e-posta iki kez gitmez; hata olursa en çok 5 kez yeniden denenir.
- **Neyi etkiler:** Yalnız site siparişleri. CepOS'un kendi e-posta otomasyonu (kuyruk ve "eposta" fonksiyonu) değişmez. Ekran değişikliği yok.

## 13.12.2026 — Kargo kolisi ölçüsü (yalnız ekran)

- **Ne:** Ayarlar › Web Sitesi › "Ödeme ve kargo" kartına **Kargo kolisi** alanları: en, boy, yükseklik (cm) ve ağırlık (kg).
- **Neden:** Ücretsiz kargo eşiğinin altındaki site siparişlerinde kargo ücreti Geliver'in o anki fiyatıdır (sahip kararı); fiyat bu koli ölçüsüne göre alınır. Kargo firması otomatik olarak en ucuzu seçilir.
- **Neyi etkiler:** Veritabanı değişikliği yok (mevcut site ayarlarına yeni bir değer). Kart, 212 canlıya uygulanınca görünür. Ölçü girilmezse sitede eşiğin altında kargo kapalı kalır, mağazadan teslim açık kalır.

## 13.12.2026 — Site siparişini tek seferde açma (213)

- **Ne:**
  - Sitenin havale ve mağazada ödeme siparişlerini açacağı yeni fonksiyon: sipariş, satırlar, indirim kodu ve ürün ayırma birlikte yazılır.
  - İndirim kodu, koruma paketi kuralı izin vermiyorsa paket ürünlerine uygulanmaz (kasadaki gibi). Önceden böyle bir sipariş satışa çevrilemiyordu.
  - Satışa çevrilemeyen siparişte "Yeniden dene" artık doğru çalışır.
  - 29 yeni test (toplam 210, hepsi geçti). Akış bu bilgisayarda site ve test veritabanıyla uçtan uca denendi.
- **Neden:** Sitede sipariş verme (teslimat, havale, mağazada ödeme) adımı.
- **Neyi etkiler:** Yalnız site siparişleri. Mağaza satışı, kasa ve mevcut ekranlar aynı çalışır. 212 ile birlikte canlıya uygulanır.

## 13.12.2026 — İndirim kodları, mağazada ödeme, ödeme ayarları (212 + ekran)

- **Ne:**
  - Web Sitesi bölümüne **İndirim kodları** sekmesi (kod ekle, düzenle, kapat; kullanım sayısı).
  - Site siparişinde **Mağazada ödendi** butonu: ödeme şekli (nakit / kart / havale) seçilir, satış yazılır.
  - Ayarlar'a **Ödeme ve kargo** kartı: havale hesabı, havale ödeme süresi, mağazada ödeme süresi, ücretsiz kargo eşiği.
  - Satışa çevrilemeyen siparişte artık yanlışlıkla "satış yazıldı" bildirimi çıkmaz, hata gösterilir.
  - 27 yeni test (toplam 181, hepsi geçti); ekranlar bu bilgisayarda test veritabanıyla tarayıcıda denendi.
- **Neden:** Sahip kararları (13.12.2026): sitede ara sıra indirim kodu, havale için 1 saat, mağazadan teslimde mağazada ödeme seçeneği.
- **Neyi etkiler:**
  - Ekran kodu canlıya gider ama **212 canlıya uygulanana kadar yeni sekme ve alanlar görünmez**.
  - İndirim kodlu site siparişleri için Web Sitesi personelinin rolünde "indirim verme" yetkisi açık olmalı.
  - Mağaza satışı, kasa ve mevcut ekranlar aynı çalışır.

## 12.12.2026 — Kusur notları ve "X puan kazan" (211 + ekran)

- **Ne:**
  - Katalogda cihaz düzenleme penceresine "Kusur notları" (yer, kusur, not).
  - Sitenin kusur notlarını ve bir üründen kazanılacak puanı okuyacağı iki yeni fonksiyon.
  - 18 yeni test; ekran bu bilgisayarda test veritabanıyla tarayıcıda denendi.
- **Neden:** Sahip kararı: sitede ürün sayfasında kusur haritası ve "bu üründen X puan kazan" yazısı olsun.
- **Neyi etkiler:**
  - Ekran kodu canlıya gider ama **211 canlıya uygulanana kadar kusur notu alanı görünmez**.
  - Mevcut katalog kayıtlarında kusur listesi boş başlar; katalog sayfası ve kasa aynı çalışır. Puan hesabı değişmez, yalnız site için önizleme eklenir.

## 12.12.2026 — CepOS'ta "Web Sitesi" bölümü, 2. parça (210 + ekran)

- **Ne:** Web Sitesi sekmesine Ana sayfa (slaytlar, güven bandı), Kategoriler, SSS ve Aksesuar kataloğu (fotoğraf, açıklama, uyumlu modeller) bölümleri. 11 yeni test; ekranlar bu bilgisayarda tarayıcıda denendi.
- **Neden:** Sitenin içeriği ve satılacak aksesuarlar CepOS'tan yönetilsin.
- **Neyi etkiler:**
  - Ekran kodu canlıya gider ama **210 canlıya uygulanana kadar bu bölümler görünmez**.
  - Uygulanınca site içeriğini yönetme yetkisi olan kişi aksesuar katalog bilgisini ve aksesuar fotoğraflarını da düzenleyebilir. Mevcut yetki kuralları (aksesuar ve cihaz kataloğu) aynen durur.

## 12.12.2026 — CepOS'ta "Web Sitesi" bölümü, 1. parça (209 + ekran)

- **Ne:**
  - Yeni "Web Sitesi" sekmesi: site siparişleri (havale onayı, hazırlanıyor, kargo, teslim, iptal) ve site ayarları.
  - İki yeni yetki, sipariş bildirimleri, koruma paketine "Nerede satılır" seçimi.
  - 18 yeni test; ekran bu bilgisayarda test veritabanıyla tarayıcıda denendi.
- **Neden:** Site siparişleri mağazadan takip edilsin; havale onayı ve kargo bilgisi CepOS'tan girilsin.
- **Neyi etkiler:**
  - Ekran kodu canlıya gider ama **209 canlıya uygulanana kadar sekme görünmez**; kasa ve diğer ekranlar aynı çalışır.
  - Uygulanınca Yönetim › Yetkiler'de "Web sitesi" grubu çıkar; müdür ve personelde kapalı başlar.
  - Yalnız siteye ait işaretlenen koruma paketi kasada görünmez. Mevcut paketler "mağaza" olarak kalır.

## 12.12.2026 — Site üyeliği ve sitede puan (208) + sadakat Edge Function kodu depoda

- **Ne:**
  - Site hesabı, SMS ile giriş, üyelik (üç ayrı onay), sitede puan kullanımı (SMS onaylı, süreli ayırma).
  - sadakat Edge Function kodu depoya alındı (önce canlıdaki hali, sonra site işlemleri ayrı bir değişiklik olarak).
  - 36 yeni test; Edge Function bu bilgisayarda sahte SMS sunucusuyla uçtan uca denendi.
- **Neden:** Sahip kararları: site hesabı ayrı, sadakat isteğe bağlı; Edge Function kodu depoda dursun.
- **Neyi etkiler:** Canlıya **henüz uygulanmadı**. Uygulanınca:
  - SMS kod kayıtlarına iki yeni amaç eklenir (`site`, `site_puan`); mevcutlar aynı kalır.
  - sadakat Edge Function'ın sürümü 2026.12.12 olur; mağazanın ve portalın kullandığı işlemler değişmez (denendi).
  - Siteden üye olan ve sadakat onayı veren müşteri, mağazadaki gibi sadakat üyesi olur (bildirim düşer).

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
