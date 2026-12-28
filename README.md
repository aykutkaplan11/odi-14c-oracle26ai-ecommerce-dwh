# E-Ticaret ve Lojistik Veri Ambarı

`Oracle AI Database 26ai Free` · `Oracle Data Integrator 14c` · `Star Schema` · `ELT` · `SCD Tip 2` · `Artımlı Yükleme`

Sipariş, müşteri, ürün ve kargo verilerini kaynak şemadan alıp yıldız şemaya yükleyen bir ODI 14c projesi. Müşteri değişikliklerinin tarihçesini tutar, siparişi verildiği tarihte geçerli olan müşteri kaydına bağlar hatalı kayıtları ayrı bir tabloya alır ve her çalıştırmada yalnızca yeni ve değişen siparişleri yükler.

Bu bir portfolyo projesidir; veriler PL/SQL ile üretilmiş sentetik verilerdir.

## Öne çıkanlar

- **SCD Tip 2:** Müşterinin şehri veya segmenti değişince eski kayıt kapatılır, yenisi açılır.
- **Tarih aralıklı fact bağlantısı:** Müşteri taşındığında eski satışlar eski şehirde kalır.
- **Artımlı yükleme:** Ürün ve fact tablolarına yalnızca yeni ve değişen kayıtlar yazılır, tablolar boşaltılmaz.
- **Veri kalitesi kontrolü:** Adedi sıfır veya negatif siparişler CKM ile ayrılır, akış durmaz.
- **Orkestrasyon ve log:** Üst paket, derlenmiş senaryoyu çağırır; satır sayıları, süre ve durum log tablosuna yazılır.
- **Hata yolu:** Bir yükleme adımı patlarsa log tablosuna `ERROR` yazılır ve paket hatalı biter.

## Mimari

```mermaid
flowchart LR
    subgraph SRC["Kaynak: ERP_OLTP"]
        S1[(MUSTERILER)]
        S2[(URUNLER)]
        S3[(SIPARISLER)]
        S4[(KARGO_LOJISTIK)]
    end
    subgraph DWH["Hedef: DWH_PROD"]
        D1[("DIM_MUSTERI<br/>SCD Tip 2")]
        D2[("DIM_URUN<br/>Merge")]
        F1[("FACT_SATIS_PERFORMANS<br/>Artımlı Merge")]
        E1[("Hata tablosu (E$)")]
        L1[("DWH_ETL_LOG")]
    end
    S1 -->|MAP_DIM_MUSTERI| D1
    S2 -->|MAP_DIM_URUN| D2
    S3 -->|MAP_FACT_SATIS_PERFORMANS| F1
    S2 --> F1
    S4 --> F1
    D1 -->|MUSTERI_SK| F1
    F1 -.->|"ADET > 0 kuralına uymayanlar"| E1
    F1 -.-> L1
    E1 --> CSV["hatali_siparisler_raporu.csv"]
```

Dönüşümler ayrı bir ETL sunucusunda değil, doğrudan veritabanında set tabanlı SQL ile çalışır.

### Paket akışı

`PKG_ORCHESTRATOR_PROD`, `PKG_ETICARET_DWH_MASTER` senaryosunu (Version 001) çağırır ve bitmesini bekler. Senaryonun adımları:

| Sıra | Adım | Yöntem |
| :-- | :-- | :-- |
| 1 | `MAP_DIM_MUSTERI` | IKM Oracle Slowly Changing Dimension |
| 2 | `MAP_DIM_URUN` | IKM Oracle Incremental Update (MERGE) |
| 3 | `MAP_FACT_SATIS_PERFORMANS` | IKM Oracle Incremental Update (MERGE), artımlı filtre ve CKM Oracle |
| 4 | `PRC_ETL_AUDIT_LOG` | ODI Procedure ve `odiRef` API |
| 5 | `EXPORT_CKM_HATALI_SIPARISLER` | OdiSqlUnload ile CSV |

İlk üç adımdan biri hata verirse akış kırmızı (`ko`) oktan `PRC_ETL_HATA_LOG` adımına gider.

![Paket akışı: başarı ve hata yolları](designer_project_tree.png)

## Veri modeli

| Tablo | Rol | Açıklama |
| :-- | :-- | :-- |
| `ERP_OLTP.MUSTERILER` | Kaynak | 500 müşteri; boşluklu isimler, tutarsız büyük/küçük harf ve boş şehirler içerir |
| `ERP_OLTP.URUNLER` | Kaynak | 50 ürün; kategori, maliyet ve liste fiyatı |
| `ERP_OLTP.SIPARISLER` | Kaynak | 10.000 sipariş; 10 tanesinin adedi bilerek `-2`. `SON_GUNCELLEME` artımlı yüklemenin baktığı tarihtir |
| `ERP_OLTP.KARGO_LOJISTIK` | Kaynak | 10 bölge için kargo firması ve ortalama teslimat süresi |
| `DWH_PROD.DIM_MUSTERI` | Boyut (SCD Tip 2) | `MUSTERI_SK`, `BASLANGIC_TARIHI`, `BITIS_TARIHI`, `AKTIF_MI` |
| `DWH_PROD.DIM_URUN` | Boyut (Tip 1) | Birim kâr ve son güncelleme tarihi |
| `DWH_PROD.FACT_SATIS_PERFORMANS` | Fact | Tutar, indirim, KDV dahil net ciro, kargo, `MUSTERI_SK` ve `KAYNAK_GUNCELLEME` |
| `DWH_PROD.E$_FACT_SATIS_PERFORMANS` | Hata | CKM'in ayırdığı kayıtlar; ilk çalıştırmada ODI oluşturur |
| `DWH_PROD.DWH_ETL_LOG` | Log | Oturum no, işlenen ve hatalı satır, süre, durum |

## Nasıl çalışıyor

### SCD Tip 2

- Şehir veya segment değişirse eski satır `AKTIF_MI = 0` yapılır, `BITIS_TARIHI` doldurulur ve yeni bir `MUSTERI_SK` ile yeni satır eklenir.
- İsim değişirse tarihçe açılmaz, mevcut satır güncellenir.
- Müşterinin ilk kaydı `01-01-1900` ile başlar; böylece müşteri tablosu yüklenmeden önceki siparişler de eşleşir.
- Güncel kaydın bitiş tarihi `01-01-2400`'dür. ODI'nin SCD modülü bu tarihi bekler.

Müşteri 1'in kapatılmış Ankara kaydı ile güncel Eskişehir kaydı, altta da sonradan eklenen müşteri 501:

![Müşteri 1'in tarihçesi ve yeni müşteri 501](scd2_musteri_tarihce.png)

### Siparişi doğru müşteri kaydına bağlamak

```sql
SIPARISLER.MUSTERI_ID = DIM_MUSTERI.MUSTERI_ID
AND SIPARISLER.SIPARIS_TARIHI >= DIM_MUSTERI.BASLANGIC_TARIHI
AND SIPARISLER.SIPARIS_TARIHI <  DIM_MUSTERI.BITIS_TARIHI
```

![Fact mapping'indeki tarih aralıklı join](map_fact_scd2_join.png)

Testte müşteri 1 Ankara'dan Eskişehir'e taşındı. Eski 10 siparişi Ankara kaydında kaldı, yeni siparişi Eskişehir kaydına bağlandı:

![Siparişlerin müşteri dönemlerine dağılımı](scd2_siparis_baglantisi.png)

### Merge ile ürün yükleme

Kaynakta değişiklik yokken çalıştırıldığında hiçbir satır işlenmez:

![Değişiklik yokken 0 kayıt](urun_merge_0_kayit.png)

Tek ürünün fiyatı değiştiğinde yalnızca o ürün güncellenir:

![Yalnızca değişen ürün güncellendi](urun_merge_guncelleme.png)

`GUNCELLEME_TARIHI` hedefte hesaplanır ve karşılaştırmaya girmez. Aksi halde `SYSDATE` yüzünden her çalıştırmada bütün ürünler değişmiş görünürdü.

### Artımlı fact yükleme

Fact mapping'indeki filtre yalnızca iki tür siparişi alır: son yüklemeden sonra değişenler ve fact tablosunda henüz olmayanlar.

```sql
SIPARISLER.SON_GUNCELLEME >
  (SELECT NVL(MAX(F.KAYNAK_GUNCELLEME), DATE '1900-01-01')
   FROM   DWH_PROD.FACT_SATIS_PERFORMANS F)
OR NOT EXISTS
  (SELECT 1
   FROM   DWH_PROD.FACT_SATIS_PERFORMANS F
   WHERE  F.SIPARIS_ID = SIPARISLER.SIPARIS_ID)
```

- `SIPARIS_TARIHI` yerine `SON_GUNCELLEME` kullanılır; böylece eski bir siparişin sonradan iptal edilmesi de yakalanır.
- Hata tablosuna ayrılan siparişler her çalıştırmada yeniden denenir. Kaynakta düzeltilen kayıt sonraki yüklemede fact tablosuna girer.
- İlk çalıştırmada fact tablosu boş olduğu için bütün siparişler yüklenir; ayrı bir ilk yükleme akışı gerekmez.

![Fact mapping'indeki artımlı filtre](fact_artimli_filtre.png)

Testte sipariş 1 iptal edildi, sipariş 10002 eklendi. Değişmeyen sipariş 2'nin yükleme saati aynı kaldı:

![Yalnızca değişen siparişler yazıldı](fact_artimli_yukleme.png)

### İş kuralları

- **Metin temizliği:** Baştaki ve sondaki boşluklar silinir, şehirler Türkçe kurallarla (`NLS_SORT=XTURKISH`) büyük harfe çevrilir, boş şehirler `BILINMIYOR` olur.
- **Segment:** `VIP` → *Ozel Kurumsal Musteri*, `STANDART` → *Standart Bireysel*, diğerleri → *Yeni Kayit*.
- **Net ciro:** `ADET × LISTE_FIYATI × (1 − INDIRIM_ORANI) × 1,20`. İptal edilen siparişlerde 0.

### Hatalı kayıtlar

`ADET > 0` kuralına uymayan 10 sipariş hata tablosuna ayrılır ve [CSV raporuna](hatali_siparisler_raporu.csv) yazılır. Bu yüzden oturum Operator'da **sarı (Warning)** görünür: akış tamamlanmış, ancak ayrılan kayıtlar vardır.

Kullanılan Knowledge Module'lerin geçici tablo adımları da uyarlandı. Yalnızca beklenen Oracle hataları (`ORA-00942`, `ORA-00955`, `ORA-01408`) geçilir, diğerleri görünür kalır.

![Orkestratör ve çağırdığı senaryo](orchestrator_scen_run.png)

<details>
<summary>SCD Tip 2 yüklemesinin ara adımları</summary>

![SCD Tip 2 yüklemesinin adımları](master_paket_tum_adimlar.png)

</details>

### Yükleme patlarsa

`PRC_ETL_HATA_LOG`, hangi adımın durduğunu `ERROR` durumuyla yazar ve ardından bilerek hata verir. Böylece hem kayıt kalır hem de üst paket hatayı görür. Aşağıdaki testte kargo tablosunun adı geçici olarak değiştirildi:

![Hata yolunun testi](hata_akisi_operator.png)

### Log kaydı

Aynı fact adımının üç farklı sonucu: tam yükleme döneminden kalma 9.991 satırlık çalıştırma, değişiklik yokken 0 satır işleyen artımlı çalıştırma ve hata testi.

![DWH_ETL_LOG kayıtları](etl_log_kaydi.png)

## Kurulum

1. **Veritabanı:** `01_setup_and_seed.sql` dosyasını `FREEPDB1` üzerinde `SYS` veya yetkili bir kullanıcıyla script olarak çalıştırın. Şemaları, tabloları, yetkileri ve test verisini oluşturur.
2. **Topology:** `DS_ORACLE_26AI` adında bir Oracle veri sunucusu tanımlayın ve `DWH_PROD` kullanıcısıyla bağlayın. `ERP_OLTP` ve `DWH_PROD` için fiziksel şemaları oluşturun; ikisinde de Work Schema olarak `DWH_PROD` seçin. `LS_ERP_OLTP` ve `LS_DWH_PROD` mantıksal şemalarını `Global` context'inde bunlara bağlayın.
3. **Import:** Önce *Models* altından `MOD_MODEL_ERP_OLTP.xml` ve `MOD_MODEL_DWH_PROD.xml`, ardından *Projects* altından `PROJ_PRJ_ETICARET_DWH.xml` dosyasını içe aktarın.
4. **CSV adımı:** `PKG_ETICARET_DWH_MASTER` içindeki `EXPORT_CKM_HATALI_SIPARISLER` adımında dosya yolunu, bağlantı adresini ve şifreyi kendi ortamınıza göre girin. Export dosyalarında şifre yoktur. Ardından senaryoyu yeniden üretin (*Regenerate*).
5. **Çalıştırma:** `PKG_ORCHESTRATOR_PROD` paketini çalıştırın.

İlk yüklemede 500 müşteri, 50 ürün ve 9.990 sipariş yüklenir; 10 sipariş hata tablosuna ayrılır. SCD Tip 2, fact bağlantısı, merge, artımlı yükleme ve hata yolu testleri `02_test_senaryolari.sql` dosyasındadır.

## Dosyalar

| Dosya | İçerik |
| :-- | :-- |
| `01_setup_and_seed.sql` | Şemalar, tablolar, yetkiler ve test verisi |
| `02_test_senaryolari.sql` | Test adımları ve beklenen sonuçlar |
| `MOD_MODEL_ERP_OLTP.xml` | Kaynak model |
| `MOD_MODEL_DWH_PROD.xml` | Hedef model, SCD kolon davranışları ve CKM kuralı |
| `PROJ_PRJ_ETICARET_DWH.xml` | Mapping, paket, prosedür, senaryo ve Knowledge Module'ler |
| `hatali_siparisler_raporu.csv` | Örnek hata raporu |

## Bilinen sınırlar ve sonraki adımlar

- Artımlı yükleme, kaynağın her değişiklikte `SON_GUNCELLEME` alanını güncellemesine dayanır. Kaynakta silinen siparişler yakalanmaz.
- Kaynakta sipariş anındaki fiyat tutulmaz. Sonradan değişen bir sipariş, ürünün güncel liste fiyatıyla yeniden hesaplanır.
- Kaynakta sipariş ile kargo arasında gerçek bir anahtar yoktur; eşleşme sipariş numarasının son hanesiyle simüle edilir.
- Tarih boyutu (`DIM_TARIH`) henüz yok.
- Akış yerel agent ile elle başlatılır; zamanlama tanımlı değildir.
