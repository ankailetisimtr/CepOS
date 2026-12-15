# CepOS – site entegrasyon haritası

Yeni web sitesi (ankailetisimtr.com) CepOS'un veritabanını ve fonksiyonlarını kullanır. Bu dosya, sitenin CepOS'ta neyi okuduğunu, neyi eklediğini ve neye dokunmadığını sade dille anlatır.
Son güncelleme: 13.12.2026 · Durum: **Site eklemeleri 201–216 ve `sadakat` site işlemleri canlıda (13.12.2026).**

## Altın kural

CepOS 1 Ocak 2027'de canlıya geçiyor. Mevcut tabloların, fonksiyonların ve Edge Function'ların davranışı **değişmez**. Site için yalnız geriye uyumlu ekleme yapılır (yeni sütun, yeni tablo, yeni fonksiyon, yeni işlem). Her ekleme önce test ortamında denenir, canlıya sahibin onayıyla uygulanır.

## Site'nin kullandığı mevcut yapılar (değişmez)

| Konu | CepOS'taki karşılığı | Sitede nerede |
| --- | --- | --- |
| Cihaz kataloğu | `catalog_public`, `catalog_items`, `catalog_photos`, `products` | Liste ve ürün sayfaları |
| Görüntülenme sayacı | `catalog_hit` | Ürün sayfası |
| Mağazada ayırma | `catalog_reserve` | Ürün sayfası |
| Fiyat alarmı | `price_alert_create`, `price_alert_cancel` | Ürün sayfası |
| Cihazını Sat | `trade_quote_info`, `trade_quote_estimate`, `trade_quote_create` | Cihazını Sat sayfası |
| Garanti belgesi, servis takibi | `device_warranty_public`, `service_track_*` | Mevcut adreslerinde kalır; site bağlantı verir |
| Telefon Koruma Paketleri | `protection_packages`, `protection_slots`, `protection_slot_items` | Paketler sayfası |
| Ömür Boyu Garanti | `warranty_packages`, `warranty_types`, `warranties` | Paketler, Hesabım |
| Sadakat | `sadakat` Edge Function (`portal_*` işlemleri) | SMS ile giriş, Hesabım |
| Satış kuralları | `complete_sale`, `protection_sale`, `warranty_sale`, `loyalty_sale` | Sipariş onayında, değiştirilmeden çağrılır |

## Eklenecekler

| # | Ekleme | Neden |
| --- | --- | --- |
| E1 | Satışa kanal bilgisi (`magaza` / `site`) ve sipariş bağlantısı | Raporlarda site satışları ayrı görünsün |
| E2 | Site siparişleri, sipariş satırları, durum geçmişi | Ödeme bekliyor → ödendi → hazırlanıyor → kargoda → teslim / iptal / iade |
| E3 | Stok ayırma | Ödeme sırasında ürün başkasına satılmasın; süre dolunca serbest kalsın |
| E4 | Koruma paketlerine kanal (`magaza` / `site` / `ikisi`) | Site paketleri ayrı içerik ve fiyatla |
| E5 | Aksesuara "Uyumlu modeller" | Paketlerde ve "modeline uyumlu ürünler"de otomatik seçim |
| E6 | Aksesuar site kataloğu (başlık, açıklama, fotoğraf) | Aksesuarlar sitede listelensin |
| E7 | Siparişi CepOS satışına çeviren köprü fonksiyon | Ödeme onayından sonra; mevcut satış kurallarını aynen kullanır |
| E8 | Site içerikleri, menü kategorileri, SSS | Ana sayfa ve menü CepOS'tan yönetilsin |
| E9 | `sadakat` fonksiyonuna site üyeliği ve sitede puan kullanımı işlemleri | Siteden üyelik ve puanla ödeme |
| E10 | ~~IMEI mağazaya geçince garantinin otomatik kapanması~~ | **CepOS'ta zaten var** (`w_product_trg`): IMEI mağaza stoğuna girince o IMEI'deki garantiler kapanır. Ekleme gerekmedi |
| E11 | CepOS'ta **Web Sitesi** bölümü | Siparişler, havale onayı, kargoya verme, paket ve içerik düzenleme |
| E12 | Ödeme türlerine `paytr` | Site kart ödemeleri POS mutabakatına karışmasın |

## Sahip kararları (12.12.2026)

- Site satışları **"Web Sitesi"** adlı sistem personeli adına yazılır (giriş yapamaz, komisyon/prim 0).
- Site kart ödemeleri `paytr` türüyle kaydedilir.
- Havale bekleyen siparişte cihaz `rezerve` görünür, aksesuar adedi stoktan düşülür; süre dolunca geri gelir.
- Aksesuar kartına "Uyumlu modeller" alanı eklenir.
- IMEI Cihazını Sat ya da takasla mağazaya geçince o IMEI'deki Ömür Boyu Garantiler otomatik kapanır.
- Test ortamı, yerel bilgisayarda çalışan Supabase kopyasıdır (yalnız yapı, müşteri verisi yok).

## Sahip kararları (13.12.2026)

- **İndirim kodu:** Ara sıra kullanılır; CepOS › Web Sitesi › İndirim kodları'ndan tanımlanır. Tüm ürünlerde geçer (telefonlar dahil), siparişte tek kod, sadakat puanıyla birlikte kullanılabilir (önce kod, kalan tutara puan).
- **Havale/EFT:** Hesap bilgisi CepOS › Web Sitesi › Ayarlar'dan girilir (bu belgede yazılmaz). Ödeme süresi 1 saat; süre dolunca sipariş iptal, ürün satışa açılır.
- **Mağazadan teslim:** Müşteri sitede öder ya da mağazada öder. Mağazada ödenecek siparişte ürün 24 saat ayrılır.
- **Kargo:** Eşiğin (500 ₺) altında kargo ücreti kargo firmasının o anki fiyatıdır.

## Migration dosyaları

| Dosya | İçerik |
| --- | --- |
| `supabase/migrations/201_site_siparisler.sql` | E1 satış kanalı, E2 site siparişleri, E12 `paytr` ödeme türü |
| `supabase/migrations/202_site_stok_ayirma.sql` | E3 süreli stok ayırma + 5 dakikada bir süresi dolanları bırakan zamanlanmış iş |
| `supabase/migrations/203_site_aksesuar_katalog.sql` | E5 uyumlu modeller, E6 aksesuar site kataloğu |
| `supabase/migrations/204_site_paketler.sql` | E4 paket kanalı, sitenin paket ve garanti okuması |
| `supabase/migrations/205_site_icerik.sql` | E8 site içerikleri, menü, SSS |
| `supabase/migrations/206_site_kopru.sql` | E7 site siparişini satışa çeviren köprü, site ayarları, müşteri eşleme, PayTR kasa hesabı |
| `supabase/migrations/208_site_uyelik_puan.sql` | E9 site üyeliği, SMS ile giriş, sitede puan kullanımı |
| `supabase/migrations/207_site_ayarlar.sql` | Başlangıç ayarları: "Kargo ücreti (site)" hizmet ürünü, puan kargo payı 3 gün |
| `supabase/migrations/209_site_personel.sql` | E11 (1. parça) CepOS "Web Sitesi" bölümü: yetkiler, havale onayı, sipariş durumu, bildirimler, paket kanalı |
| `supabase/tests/site_eklemeleri.test.sql` | 34 test (mağaza satışının aynen çalıştığı dahil) |
| `supabase/tests/site_uyelik.test.sql` | 36 test: kod, giriş, üyelik (sadakatli / sadakatsiz), deneme sınırları, puan ayırma / bırakma / kesinleşme |
| `supabase/functions/sadakat/index.ts` | sadakat Edge Function kodu (site işlemleri eklendi) |
| `supabase/tests/site_ayarlar.test.sql` | 5 test: başlangıç ayarları |
| `supabase/migrations/210_site_icerik_ekranlari.sql` | E11 (2. parça): içerik/katalog ekranları için ek izinler, aksesuar fotoğraf klasörü |
| `supabase/tests/site_icerik_ekranlari.test.sql` | 11 test: site yetkilisi katalog ve fotoğraf düzenler, yetkisiz personel düzenleyemez |
| `supabase/tests/site_personel.test.sql` | 18 test: yetki, havale onayı, hazırlanıyor / kargo / teslim, iptalde stok geri gelir |
| `supabase/tests/site_kopru.test.sql` | 32 uçtan uca test: havale ve kart siparişi, paket, garanti, kargo, puan bekleme, hata durumu |
| `supabase/migrations/211_site_kusur_puan.sql` | Kusur notları (`catalog_items.defects`), sitenin kusur ve puan okuması |
| `supabase/tests/site_kusur_puan.test.sql` | 18 test: kusur notu biçimi, yalnız yayındaki cihazın notları, puan önizlemesi (yüzde / sabit, puan dışı, program kapalı) |
| `supabase/migrations/212_site_kod_magaza.sql` | İndirim kodları (`web_coupons`), mağazada ödeme, köprüde kod indirimi, site ödeme ayarlarının varsayılanları |
| `supabase/tests/site_kod_magaza.test.sql` | 27 test: kod tanımı ve yetki, kod doğrulama (süre, sınır, en az tutar, Türkçe harf), indirimin kalemlere dağılması, mağazada ödeme |
| `supabase/migrations/215_site_siparislerim.sql` | Hesabım: site siparişleri listesi, sonradan sadakate katılan hesabın portal oturumu |
| `supabase/tests/site_siparislerim.test.sql` | 10 test: kendi siparişleri (misafir dahil), başkasınınki gelmez, sınır, geçersiz oturum, portal oturumu |
| `supabase/migrations/216_site_cihazini_sat.sql` | Sitede Cihazını Sat: değerleme talebine teslim yolu, ödeme tercihi, takas bonusu; site bilgi ve talep işlemleri |
| `supabase/tests/site_cihazini_sat.test.sql` | 17 test: ayarların okunması, mağaza ve kargo talebi, takas bonusu, aynı cihazda talebin güncellenmesi, hatalar, yetki |
| `supabase/migrations/218_site_kaplama_secenek_model.sql` | Çok seçenekli varyant (seçenek adları), stoksuz ana ürün, telefon modeli listesi; katalog ve puan önizlemesi stoksuz varyantları da kapsar |
| `supabase/migrations/219_site_ic_fonksiyon_yetki.sql` | Aksesuar uyumluluk yardımcısı yalnız site fonksiyonlarının içinden çalışır |
| `supabase/migrations/220_site_sistem_hesabi.sql` | Web Sitesi personeli sistem hesabı olur (personel raporlarında görünmez); mağaza hedefi site satışlarını saymaz; `site_rapor` (Web Sitesi › Rapor) |
| `supabase/migrations/221_site_prim_magaza.sql` | Mağaza aksesuar cirosuna bakan primler web sitesi satışlarını saymaz |
| `supabase/migrations/222_takas_destegi.sql` | Takas Desteği kuponu: `trade_coupons`, `takas_destegi_public` (sitedeki tutar), `web_kod_quote` (ödeme sayfasında kod denetimi), site siparişinde kuponun ayrılması ve kullanılması |
| `supabase/migrations/223_takas_eposta_onizleme.sql` | Takas Desteği kuponu e-postası için önizleme / deneme örneği ve tür listesi |
| `supabase/tests/site_kaplama_secenek_model.test.sql` | 21 test: seçenek adı kuralları, stoksuz varyantın katalogda ve siparişte davranışı, varyantsız hizmetin katalogda görünmemesi, telefon listesi yetkisi |

### Köprü nasıl çalışır (E7)

- Ödeme onaylanınca site sunucusu `web_order_paid` çağırır. Köprü satışı **Web Sitesi** personeli adına, kasanın kullandığı fonksiyonlarla aynen yazar (`complete_sale`, `protection_sale`, `warranty_sale`, `loyalty_sale`). Stok, kâr, prim, garanti ve puan kuralları mağazadakiyle aynıdır.
- Satış `channel='site'` ve sipariş bağlantısıyla işaretlenir. Kart ödemesi `paytr` türüyle ve kasada ayrı bir "PayTR (aktarım bekleyen)" hesabına yazılır; POS'a karışmaz.
- Kargo ücreti, CepOS'taki bir "kargo" hizmet ürünüyle fişe girer.
- Siteden kazanılan puan en erken 14 gün + kargo payı (3 gün) = 17 gün sonra kullanılabilir (cayma hakkı).
- Satışa çevrilemezse (ör. fiyat değişmiş) sipariş "ödendi" kalır, stok serbest kalmaz ve sipariş geçmişine personel için uyarı yazılır.
- Puan kullanılan siparişte köprü, ayrılan puanı mağazanın puan harcama kuralıyla kesinleştirir.

### Site üyeliği ve puan (E9)

- Site hesabı ayrıdır; sadakat programı isteğe bağlıdır. Üç ayrı onay: üyelik + KVKK (zorunlu), sadakat, ticari ileti (İYS).
- Giriş: telefon + SMS kodu. Sadakat üyesinin site oturumu, mevcut portal işlemlerinde de (puan, fişler, izinler) geçerlidir.
- Sadakat üyeliği mağazanın üyelik fonksiyonuyla açılır; kurallar ve bildirimler aynıdır.
- Sitede puan: müşteri SMS koduyla onaylar, puan ödeme başlarken ayrılır; ödeme onayında kesinleşir, başarısızlıkta ya da süre dolunca geri bırakılır.
- sadakat Edge Function'a eklenen işlemler: `site_kod`, `site_giris`, `site_kayit`, `site_bilgi`, `site_guncelle`, `site_puan_kod`, `site_cikis`. Mağazanın mevcut işlemleri değişmedi. Bu işlemler, müşterinin kendi tarayıcısından çağrılır (portal gibi).
- Puan ayırma (`web_points_hold`) yalnız site sunucusundan çağrılır.

### CepOS'ta Web Sitesi bölümü (E11, 1. parça)

- Yeni sekme: **Operasyon › Web Sitesi**. Yalnız 209 kurulduktan sonra ve yetkisi olana görünür.
- Yeni yetkiler: "Web sitesi siparişlerini yönetir" ve "Web sitesi içeriğini ve ayarlarını yönetir". Sahipte açık; müdür ve personelde kapalı başlar (Yönetim › Yetkiler › Web sitesi).
- Siparişler: liste, durum filtresi, ayrıntı; "Havale geldi, onayla", "Hazırlanıyor", "Kargoya ver" (takip no), "Teslim edildi", ödeme bekleyen siparişi iptal. Satışa çevrilemeyen sipariş kırmızıyla en üstte durur; sorun giderilince "Yeniden dene".
- Ödenmiş sipariş bu ekrandan iptal edilmez; iade mağazadaki İade ve Değişim akışıyla satış üzerinden yapılır.
- Bildirim: havale bekleyen sipariş, yeni ödenmiş sipariş, satışa çevrilemeyen sipariş (acil).
- Ayarlar: Web Sitesi personeli seçimi ve hazır olup olmadığı kontrolü, kargo hizmet ürünü, puan kargo payı.
- Koruma paketlerinde "Nerede satılır" seçimi (mağaza / site / ikisi). Yalnız siteye ait paket, kasadaki paket seçiminde ve önerisinde görünmez.

### CepOS'ta Web Sitesi bölümü (E11, 2. parça)

- Web Sitesi sekmesine dört bölüm eklendi (yalnız 210 kurulunca ve "Web sitesi içeriğini ve ayarlarını yönetir" yetkisiyle):
  - **Ana sayfa:** slaytlar (`site_content.ana_slaytlar`: etiket, başlık, açıklama, öne çıkan bilgiler, arka plan tonu, bir cihaz, kategori ya da sayfa bağlantısı; fiyat cihazdan gelir. Sayfa bağlantılı "görsel slayt" (`page`: yenilenmis, sifir, 2el, aksesuar, kaplama) stoksuz tanıtımdır, fiyat göstermez. `model`: vitrindeki 3D telefon, sitedeki `public/modeller/<model>.glb`; boşsa cihaza göre) ve güven bandı (`site_content.guven_bandi`: büyük yazı + açıklama).
  - **Kategoriler:** `site_categories` (ad, adres, alt yazı, tür, üst kategori, menüde, sıra). Ürün seçimi `filter` alanında: cihazda `cat` + `durum` (sifir / yenilenmis / 2el), aksesuarda CepOS aksesuar kategorisi (`category`), sayfada `path`.
  - **SSS:** `site_faq` (genel / kategori / aksesuar).
  - **Aksesuar kataloğu:** `accessory_catalog`, `accessory_models`, `accessory_catalog_photos`. Fotoğraflar cihaz kataloğunun fotoğraf alanında, `aksesuar/` klasöründe.
- Sitede yayında olup fotoğrafı ya da uyumlu modeli olmayan aksesuar listede kırmızı uyarıyla görünür.

### Kusur haritası ve puan yazısı (211)

- **Kusur notları:** Katalog › cihaz düzenleme penceresinde "Kusur notları" (yalnız 211 kurulunca). Her satır: yer (ön / arka / yan), kısa başlık, isteğe bağlı not; en çok 10. `catalog_items.defects` alanında durur.
- Site, notları `site_device_defects_public(cihaz)` ile okur: yalnız katalogda yayında, stokta ya da rezerve cihazlar. Ürün sayfasında numaralı "kusur haritası" olarak görünür.
- **Puan:** Site, `site_points_preview(tür, id)` ile "bu üründen X puan kazan" sayısını okur. Hesap kasadaki kazanımla aynıdır (yüzde ya da sabit kural, puan dışı listesi, konsinye ayarı). Fişe bağlı sınırlar (günlük sınır vb.) bu sayıda yoktur. Program kapalıysa ya da ürün puan dışıysa site yazıyı göstermez.

### İndirim kodları ve mağazada ödeme (212)

- **İndirim kodları:** `web_coupons` tablosu (kod, yüzde ya da tutar, en az sepet tutarı, başlangıç/bitiş, kullanım sınırı, açık/kapalı). CepOS'ta site içeriğini yöneten tanımlar.
- Site sunucusu kodu `web_coupon_check(kod, ürün toplamı)` ile doğrular; dönen indirimi siparişe `discount`, `coupon_id`, `coupon_code` olarak yazar. Kullanım sayısına iptal edilmeyen siparişler girer.
- Köprü, kod indirimini ürün kalemlerine tutar oranında dağıtır (kargo hariç), sonra puanı uygular. Satış kaydı bu yüzden kalem indirimi içerir; Web Sitesi personelinin rolünde **indirim verme** yetkisi açık olmalı (Ayarlar ekranı uyarır).
- **Mağazada ödeme:** Siparişte ödeme şekli `magaza` (yalnız mağazadan teslimde). Ürünler ayrılır; personel siparişi açıp **Mağazada ödendi** der, nakit / kart (POS) / havale seçer; satış o ödeme şekliyle yazılır. Süre dolunca sipariş iptal olur.
- **Ayarlar:** `havale_bekleme_dk` (60), `magaza_bekleme_saat` (24), `kargo_ucretsiz_esik` (500) ve havale hesap bilgisi. Site bu ayarları okur.

### Siparişi tek seferde açma (213)

- Site sunucusu siparişi `web_order_create(sipariş)` ile açar (yalnız service role). Sipariş, satırları (paket alt satırları ve garanti bilgisiyle), indirim kodu ve ürün ayırma tek işlemde yazılır; biri olmazsa hiçbiri yazılmaz.
- Ödeme şekli şimdilik havale ya da mağazada ödeme. Bekleme süresi ayardan okunur (havale dakika, mağaza saat).
- Fonksiyon tutarı kendisi yeniden hesaplar; sitenin gösterdiği tutarla 1 kuruştan fazla fark varsa sipariş açılmaz ve "Sepet tutarı değişti" der.
- Aynı müşteriden ya da aynı ağdan son bir saatte 3 ödenmemiş sipariş varsa yenisi açılmaz.
- İndirim kodu artık `web_coupon_quote(kod, ürün toplamı, paket payı)` ile denenir: koruma paketleri, paket kuralında "ayrıca iskonto" kapalıysa kodun geçtiği tutara girmez (kasadaki kuralla aynı). Köprü de kodu bu ürünlere dağıtmaz.
- Satışa çevrilemeyen bir siparişte "Yeniden dene", ayrılmış ürünleri doğru açar (stok iki kez düşmez).

### Kargo ücreti (eşiğin altı)

- Site, ayarlardaki `kargo_koli` değerini (en, boy, yükseklik cm; ağırlık kg) okur ve Geliver fiyat listesinden en ucuz firmanın KDV dahil fiyatını alır. Geliver'e yalnız koli ölçüsü gider, müşteri bilgisi gitmez.
- Kargo ücreti siparişe `shipping_fee` olarak, önerilen firma `shipping.carrier_hint` olarak yazılır. Köprü ücreti "Kargo ücreti (site)" hizmet ürünüyle fişe ekler.

### Sipariş e-postaları (214)

- Site sunucusu `web_order_mail_due()` ile gönderilecek e-postaları alır: son 3 günde açılan siparişler için "alındı", sipariş geçmişindeki durum değişiklikleri için "ödendi", "kargoda", "teslim", "iptal". Müşteri e-postası olmayan sipariş gelmez.
- Gönderimden sonra `web_order_mail_mark()` ile sonucu `web_order_mails` tablosuna yazar (gönderildi / hata / atlandı). Gönderilen tekrar gelmez; hatalı olan en çok 5 kez denenir.
- Gönderim sitenin kendi Resend anahtarıyla yapılır: sipariş verilince hemen, sonra birkaç dakikada bir çalışan zamanlayıcıyla. CepOS'un `email_queue` / "eposta" otomasyonu kullanılmaz.

### Hesabım (215)

- Giriş: müşterinin tarayıcısı sadakat fonksiyonunun `site_kod`, `site_giris`, `site_kayit` işlemlerini çağırır. Dönen oturum anahtarı sitenin sunucusunda, tarayıcı betiklerinin okuyamadığı bir çerezde 90 gün durur.
- Hesabım sayfası site sunucusunda şu fonksiyonları oturum anahtarıyla çağırır: `site_account_info`, `site_account_update`, `site_logout`; sadakat üyesi için `ly_portal_info`, `ly_portal_kasa`, `ly_portal_sales`, `ly_portal_prefs`, `ly_portal_kvkk`.
- `site_orders(anahtar)` (yeni): hesabın site siparişleri; hesabın müşteri kaydına bağlı ya da aynı telefonla verilmiş siparişler (üye olmadan verilenler dahil), yeniden eskiye.
- `site_portal_session(anahtar)` (yeni): oturum açıkken sadakat programına katılan hesap için aynı anahtarla portal oturumu açar; yeniden giriş gerekmez.

### Cihazını Sat (216)

- Site, `site_trade_info()` ile mevcut online değerleme bilgisini (model ve hafıza listesi, randevu günleri ve saatleri) ve iki site ayarını okur: `takas_bonus` (yüzde) ve `cihaz_kargo` ({açık mı, müşteriye gösterilecek kargo talimatı}).
- Tahmini fiyat mevcut `trade_quote_estimate` ile hesaplanır (katalogdaki kurallar aynen).
- Talep `site_trade_create` ile açılır: katalog formundaki kurallar ve sınırlar aynıdır; ek olarak teslim yolu (mağaza / kargo), ödeme tercihi (nakit-IBAN / takas) ve takas bonusu `trade_requests` tablosuna yazılır (`channel = 'site'`). Kargoda randevu sorulmaz.
- CepOS'ta talepler aynı "Takas talepleri" listesinde görünür; siteden gelenlerde "Site", "Kargo ile gönderecek", "Takas +%X" ya da "Nakit / IBAN" etiketi vardır. Ayarlar: Web Sitesi › Ayarlar › Cihazını Sat.

### Kaplama: çok seçenekli ve stoksuz varyant, telefon modelleri (218)

- **Seçenek adları:** `accessory_families.option_names` (2 ya da 3 ad, ör. Doku, Desen, Renk). Doluysa varyant adı bölümleri bu sırayla " · " ile yazılır (ör. "Süet · Mat · Siyah"). Satış, stok ve raporlar varyant adını olduğu gibi kullanır; site adı bölüp seçim kutuları gösterir. Boşsa eskisi gibi tek "varyant adı".
- **Stoksuz ana ürün:** `accessory_families.made_to_order`. Açıkken ana ürünün tüm varyantları "stok takibi yok" (`is_service`) olur; yeni eklenen varyant da stoksuz başlar. Siparişe göre üretilen ürünler içindir (kaplama). Satış, iade ve site siparişi mevcut hizmet akışıyla çalışır; puan hizmet oranıyla hesaplanır. Ayar: Aksesuarlar › Ana ürünü düzenle (`set_accessory_family_options`).
- **Katalog:** `accessory_catalog_public` stoksuz varyantları da döndürür (`in_stock` her zaman doğru) ve yeni alanlar ekler: `family_id`, `family`, `options`, `made_to_order`. Varyantsız hizmetler (kargo ücreti, garanti paketleri) eskisi gibi katalogda yoktur. `site_points_preview` aynı kurala uyar.
- **Telefon modelleri:** `phone_models` (marka, model, sıra, açık). Site, model bulucuda `phone_models_public()` ile yalnız açık modelleri okur. CepOS › Web Sitesi › Telefon modelleri ekranından düzenlenir (`manage_site`). Yazım, `accessory_models` kayıtlarıyla aynıdır (ör. "Galaxy Z Flip7").
- **Kesim modeli:** Kaplama siparişinde müşterinin seçtiği telefon `web_order_lines.meta` içinde `{brand, model}` olarak tutulur; CepOS sipariş ekranında "Kesim modeli" olarak görünür. Veritabanı değişikliği gerekmez.

### Sipariş takibi

- Site, sipariş sayfasında `web_orders.cargo` içindeki kargo firması, takip numarası, kargoya verilme ve teslim zamanını gösterir. `cargo.url` (https) kayıtlıysa takip bağlantısı da gösterilir. Veritabanı değişikliği yok.

Numaralar 200'lü aralıkta: CepOS'un kendi migration'larıyla (şu an 163'e kadar) çakışmasın diye.

## Yeni Supabase API anahtarlarına geçiş (sahip kararı, 14.12.2026)

Supabase'in eski anahtarları (anon ve service_role) 2027 başında kalkıyor. Yerine `sb_publishable_…` (herkese açık) ve `sb_secret_…` (yalnız sunucu) anahtarları geliyor. Eski anahtarlar kapatılınca onları kullanan her şey durur. Bu yüzden kapatmadan önce aşağıdakilerin hepsi yeni anahtarlara geçmelidir. Anahtar değerleri hiçbir zaman bu depoya yazılmaz.

**Site (tamamlandı):**
- Site yalnız yeni anahtarları kullanır: `SUPABASE_PUBLISHABLE_KEY` (tarayıcı ve herkese açık okuma) ve `SUPABASE_SECRET_KEY` (yalnız site sunucusu).
- `sadakat` çağrılarında anahtar yalnız `apikey` başlığında gider.
- Canlıda denendi: herkese açık okuma, Hesabım işlemleri ve yalnız sunucuya açık fonksiyonlar yeni anahtarlarla çalışıyor. Herkese açık anahtarla sunucu fonksiyonu çağrılınca istek reddediliyor.

**CepOS'ta yapılacaklar (eski anahtarlar kapatılmadan önce):**
1. `index.html` ve `katalog.html`: içlerindeki herkese açık anahtar, yeni `sb_publishable_…` anahtarıyla değiştirilir. Personel girişten sonra kendi oturumuyla çalıştığı için yetkiler değişmez.
2. Edge Function'lar (`sadakat`, `push-notify`, `eposta`, `yedek`, `cepos-asistan`, `fx-rate`, `user-admin`): `SUPABASE_SERVICE_ROLE_KEY` / `SUPABASE_ANON_KEY` yerine Supabase'in verdiği `SUPABASE_SECRET_KEYS` / `SUPABASE_PUBLISHABLE_KEYS` okunur. Bunlar JSON biçimindedir; `default` adlı anahtar kullanılır. Davranış değişmez, yalnız okunan anahtar değişir.
3. `fx-rate` ve `user-admin` JWT doğrulamasıyla çalışıyor. Personel oturumuyla çağrıldıkları sürece sorun yok. Yalnız anahtarla çağrılan bir yol varsa o yol ayrıca ele alınır.
4. Veritabanından Edge Function çağıran webhook'lar (ör. `notifications` tablosundaki `push-bildirim`) ve zamanlanmış işler (pg_cron) yeni anahtarla yeniden kurulur.
5. Sıra: her parça ayrı dalda yapılır ve test edilir. Sahibin onayıyla canlıya alınır. Hepsi geçince eski anahtarlar Supabase panelinden kapatılır. Kapatma işini sahip yapar.

## Dokunulmayacaklar

- Mevcut tabloların sütunları, kuralları ve yetkileri; mevcut fonksiyonların gövdeleri; mevcut Edge Function işlemleri.
- `katalog.html` ve sadakat portalının mevcut adresleri (site açılınca yalnız yönlendirme yapılır).
