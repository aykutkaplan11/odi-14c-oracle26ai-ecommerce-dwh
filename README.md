# 🚀 E-Ticaret & Lojistik Kurumsal Veri Ambarı (ODI 14c & Oracle AI Database 26ai)

Bu proje, **Oracle Data Integrator (ODI) 14c** ve **Oracle AI Database 26ai Free** kullanılarak geliştirilmiş, uçtan uca **ELT (Extract, Load, Transform)** mimarisine sahip kurumsal bir **Veri Ambarı (Data Warehouse - Star Schema)** uygulamasıdır.

Geleneksel ETL araçlarının aksine, veri dönüşümleri ayrı bir ara sunucu yerine doğrudan **Oracle Veritabanı SQL motoru üzerinde (Set-Based Processing)** çalıştırılarak yüksek performans elde edilmiştir.

---

## 🏗️ Mimari ve Veri Akışı (ELT Pipeline)

```text
[Kaynak Katman: ERP_OLTP]                [ODI 14c ELT Engine]               [Hedef Veri Ambarı: DWH_PROD]
─────────────────────────                ────────────────────               ────────────────────────────
• MUSTERILER (500 satır)     ──►  MAP_DIM_MUSTERI (NLS_UPPER Clean)   ──►  DIM_MUSTERI (500 satır)
• URUNLER (50 satır)         ──►  MAP_DIM_URUN (Profit Calculation)   ──►  DIM_URUN (50 satır)
• SIPARISLER (10.000 satır)  ┐
• URUNLER (50 satır)         ├──► MAP_FACT_SATIS_PERFORMANS           ──►  FACT_SATIS_PERFORMANS (9.990 satır)
• KARGO_LOJISTIK (10 satır)  ┘    (3-Way Join + Quality & Iptal Filter)
```

---

## ⚙️ Öne Çıkan Özellikler ve İş Kuralları

* **Yıldız Şema (Star Schema) Modelleme:** Boyut tabloları (`DIM_MUSTERI`, `DIM_URUN`) ve ana olgu tablosu (`FACT_SATIS_PERFORMANS`) ile analitik raporlamaya hazır veri modeli.
* **Türkçe Karakter Duyarlı Veri Temizleme (`MAP_DIM_MUSTERI`):**
  * Başta ve sonda kalan boşlukların temizlenmesi, standart isim formatlaması (`INITCAP(TRIM(...))`).
  * Türkçe karakter bozulmalarını önlemek için `NLS_UPPER(TRIM(SEHIR), 'NLS_SORT=XTURKISH')` ile `'istanbul'` → `'İSTANBUL'` normalizasyonu ve eksik (`NULL`) şehir kayıtlarının `'BILINMIYOR'` olarak standartlaştırılması.
  * Segment kodlarının iş birimi açıklamalarına dönüştürülmesi (`CASE` ifadeleri).
* **Finansal Hesaplamalar ve İptal Sipariş Kuralı (`MAP_DIM_URUN` & `MAP_FACT_SATIS_PERFORMANS`):**
  * Ürün bazlı birim kâr marjı hesaplaması (`LISTE_FIYATI - MALIYET`).
  * Sipariş bazında Brüt Tutar, İndirim Tutarı ve **%20 KDV Dahil Net Ciro** hesaplamaları.
  * **İptal Sipariş Kontrolü:** `DURUM = 'IPTAL'` olan siparişlerin ciroyu yapay olarak şişirmesini önlemek amacıyla net ciro tutarlarının otomatik olarak `0` hesaplanması (`CASE WHEN DURUM = 'IPTAL' THEN 0 ...`).
  * 3 farklı kaynak tablonun (`SIPARISLER`, `URUNLER`, `KARGO_LOJISTIK`) dinamik `JOIN` ile birleştirilmesi (`MOD(SIPARIS_ID, 10) = BOLGE_KODU`).
* **Veri Kalitesi Filtresi (Data Quality Filtering):**
  * Kaynak sistemdeki hatalı negatif adetli (`ADET <= 0`) 10 bozuk sipariş kaydı ELT aşamasında elenerek hedef veri ambarına yalnızca **9.990** geçerli siparişin aktarılması.
* **Idempotent (Tekrar Çalıştırılabilir) Yükleme & Orkestrasyon (`PKG_ETICARET_DWH_MASTER`):**
  * Tüm akışlarda `IKM Oracle Control Append` (`TRUNCATE = True`) yapılandırılarak paketin art arda yeniden çalıştırılmasında `ORA-00001` çakışması veya veri çiftlenmesi yaşanmaması.
  * Önce boyut tablolarının (`DIM_MUSTERI` → `DIM_URUN`), ardından ana olgu tablosunun (`FACT_SATIS_PERFORMANS`) bağımlılık sırasına göre tek paket üzerinden otomatik yürütülmesi.
* **Veritabanı Güvenliği (Least Privilege):**
  * Kurulum scriptinde şifreler parametre olarak (`ACCEPT ... HIDE`) alınır ve şemalara `DBA` yerine yalnızca gerekli minimum yetkiler (`CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE SEQUENCE`) tanımlanır.

---

## 📊 Çalıştırma Sonuçları & Idempotency Kanıtı

### 1. Tekrar Çalıştırılabilirlik (Idempotent Execution) Testi
`PKG_ETICARET_DWH_MASTER` paketi art arda çalıştırıldığında tüm adımlar sıfır hatayla (`Return Code: 0`) tamamlanmakta ve veri tutarlılığı korunmaktadır:

![ODI Idempotent Execution](operator_idempotent_run.png)

### 2. İlk Yükleme İstatistikleri (10.540 Satır - 1 Saniyenin Altında)

![ODI Operator Execution Result](operator_execution_result.png)

### 3. Master Paket Orkestrasyon Diyagramı (`PKG_ETICARET_DWH_MASTER`)

![ODI Package Orchestration](package_orchestration.png)

---

## 🛠️ Kurulum ve Çalıştırma Adımları

1. **Veritabanı Şemaları ve Test Verisi:** `01_setup_and_seed.sql` dosyasını Oracle AI Database 26ai (`FREEPDB1`) üzerinde çalıştırarak `ERP_OLTP` ve `DWH_PROD` şemalarını, tabloları ve 10.550 satırlık PL/SQL test verisini oluşturun.
2. **ODI Topology Ayarları:** Oracle Data Server (`DS_ORACLE_26AI`) ve Logical Schema (`LS_ERP_OLTP`, `LS_DWH_PROD`) tanımlarını yapılandırın.
3. **Model ve Proje İçe Aktarma (Import):** Bu repoda yer alan Model XML dosyalarını (`MODEL_ERP_OLTP`, `MODEL_DWH_PROD`) `Designer > Models` altına, `PROJ_PRJ_ETICARET_DWH.xml` dosyasını ise `Designer > Projects` altına **Import** ile içeri aktarın.
4. **Çalıştırma:** `PKG_ETICARET_DWH_MASTER` paketini çalıştırın ve sonuçları `Operator` sekmesinden izleyin.

---

## 🗺️ Yol Haritası (v2.0 Planlanan Geliştirmeler)

* **CKM (Check Knowledge Module) ile Hata Yakalama:** Hatalı kayıtların filtrelenmesi yerine `E$_FACT_SATIS_PERFORMANS` (Error Hospital) tablosuna izole edilerek raporlanması.
* **Tarih Boyutu (`DIM_TARIH`) ve SCD Tip 2:** Müşteri şehir/segment değişimlerinin tarihçe tutularak (`SURROGATE_KEY`, `VALID_FROM`, `VALID_TO`) saklanması.
* **Özel ETL Audit & Loglama Mekanizması:** ODI Variables ve ODI Procedures kullanılarak her çalışmanın başlangıç/bitiş zamanı ve satır sayılarının özel bir `DWH_ETL_LOG` tablosuna kaydedilmesi.
