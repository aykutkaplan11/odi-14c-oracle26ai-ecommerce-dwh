# 🚀 E-Ticaret & Lojistik Kurumsal Veri Ambarı (ODI 14c & Oracle AI Database 26ai) — v2.0

Bu proje, **Oracle Data Integrator (ODI) 14c** ve **Oracle AI Database 26ai Free** kullanılarak geliştirilmiş, uçtan uca **ELT (Extract, Load, Transform)** mimarisine sahip kurumsal bir **Veri Ambarı (Data Warehouse - Star Schema)** uygulamasıdır.

Geleneksel ETL araçlarının aksine, veri dönüşümleri ayrı bir ara sunucu yerine doğrudan **Oracle Veritabanı SQL motoru üzerinde (Set-Based Processing)** çalıştırılarak yüksek performans elde edilmiştir.

---

## 🏗️ Mimari ve 5 Adımlı Uçtan Uca ELT Pipeline (`PKG_ETICARET_DWH_MASTER`)

```text
[Kaynak Katman: ERP_OLTP]                [ODI 14c ELT Engine]                    [Hedef Katman & Otomasyon]
─────────────────────────                ────────────────────                    ──────────────────────────
• MUSTERILER (500 satır)     ──► 1. MAP_DIM_MUSTERI (NLS_UPPER & SCD2)      ──► DWH_PROD.DIM_MUSTERI (Surrogate Key)
• URUNLER (50 satır)         ──► 2. MAP_DIM_URUN (Profit Margin)            ──► DWH_PROD.DIM_URUN (50 satır)
• SIPARISLER (10.000 satır)  ┐
• URUNLER (50 satır)         ├─► 3. MAP_FACT_SATIS_PERFORMANS (CKM Oracle)  ──► DWH_PROD.FACT_SATIS_PERFORMANS (9.990)
• KARGO_LOJISTIK (10 satır)  ┘                                              ──► DWH_PROD.E\$_FACT_SATIS_PERFORMANS (10 Hata)
                                 4. PRC_ETL_AUDIT_LOG (odiRef API)          ──► DWH_PROD.DWH_ETL_LOG (Audit Kaydı)
                                 5. EXPORT_CKM_HATALI_SIPARISLER            ──► hatali_siparisler_raporu.csv (Otomatik CSV)
```

---

## ⚙️ Kurumsal Özellikler ve İş Kuralları

* **Yıldız Şema (Star Schema) & SCD Tip 2 Modelleme (`DIM_MUSTERI`):**
  * Boyut tablosu **Surrogate Key (`MUSTERI_SK`)**, **Natural Key (`MUSTERI_ID`)**, `BASLANGIC_TARIHI`, `BITIS_TARIHI` ve `AKTIF_MI` kolonlarıyla Slowly Changing Dimension Type 2 (SCD Tip 2) yapısında modellenmiştir.
* **Türkçe Karakter Duyarlı Veri Temizleme (`MAP_DIM_MUSTERI`):**
  * Başta ve sonda kalan boşlukların temizlenmesi (`INITCAP(TRIM(...))`).
  * Türkçe karakter bozulmalarını önlemek için `NLS_UPPER(TRIM(SEHIR), 'NLS_SORT=XTURKISH')` ile `'istanbul'` → `'İSTANBUL'` normalizasyonu ve eksik (`NULL`) şehir kayıtlarının `'BILINMIYOR'` olarak standartlaştırılması.
* **Finansal Hesaplamalar ve İptal Sipariş Kuralı (`MAP_DIM_URUN` & `MAP_FACT_SATIS_PERFORMANS`):**
  * Ürün bazlı birim kâr marjı hesaplaması (`LISTE_FIYATI - MALIYET`).
  * Sipariş bazında Brüt Tutar, İndirim Tutarı ve **%20 KDV Dahil Net Ciro** hesaplamaları.
  * **İptal Sipariş Kontrolü:** `DURUM = 'IPTAL'` olan 990 siparişin ciroyu yapay olarak şişirmesini önlemek amacıyla net ciro tutarlarının otomatik olarak `0` hesaplanması.
* **CKM Hata Hastanesi (`CKM Oracle` & `E$_FACT_SATIS_PERFORMANS`):**
  * Hatalı kayıtların sessizce filtrelenmesi yerine, model üzerinde tanımlanan `CHK_POZITIF_SIPARIS_ADEDI` (`ADET > 0`) kuralıyla negatif adetli 10 sipariş otomatik yakalanarak **`E$_FACT_SATIS_PERFORMANS`** hata tablosuna izole edilir.
* **Özel ETL Audit & Loglama (`PRC_ETL_AUDIT_LOG` & `odiRef` API):**
  * ODI Procedure ve `odiRef.getPrevStepLog(...)` API'si kullanılarak her çalışmanın paket adı, adım adı, işlenen satır sayısı (`9.990`), hatalı satır sayısı (`10`) ve durumu (`WARNING` / `SUCCESS`) **`DWH_PROD.DWH_ETL_LOG`** tablosuna kaydedilir.
* **ODI Tools ile Otomatik CSV Hata Raporu (`OdiSqlUnload`):**
  * Paket tamamlandığında `OdiSqlUnload` aracı devreye girerek hata tablosundaki 10 hatalı siparişi otomatik olarak **`hatali_siparisler_raporu.csv`** dosyasına aktarır.
* **Veritabanı Güvenliği (Least Privilege):**
  * Kurulum scriptinde şifreler parametre olarak (`ACCEPT ... HIDE`) alınır ve şemalara `DBA` yerine yalnızca gerekli minimum yetkiler tanımlanır.

---

## 📊 Çalıştırma Sonuçları

### 1. v2.0 Uçtan Uca 5 Adımlı Pipeline (CKM + Audit Log + CSV Export)
![ODI v2 Pipeline Execution](v2_pipeline_audit_csv.png)

### 2. Tekrar Çalıştırılabilirlik (Idempotent Execution) Testi
![ODI Idempotent Execution](operator_idempotent_run.png)

### 3. İlk Yükleme İstatistikleri (10.540 Satır - 1 Saniyenin Altında)
![ODI Operator Execution Result](operator_execution_result.png)

---

## 🛠️ Kurulum ve Çalıştırma Adımları

1. **Veritabanı Şemaları ve Test Verisi:** `01_setup_and_seed.sql` dosyasını Oracle AI Database 26ai (`FREEPDB1`) üzerinde çalıştırarak `ERP_OLTP` ve `DWH_PROD` şemalarını, tabloları ve 10.550 satırlık PL/SQL test verisini oluşturun.
2. **ODI Topology Ayarları:** Oracle Data Server (`DS_ORACLE_26AI`) ve Logical Schema (`LS_ERP_OLTP`, `LS_DWH_PROD`) tanımlarını yapılandırın.
3. **Model ve Proje İçe Aktarma (Import):** Bu repoda yer alan Model XML dosyalarını (`MODEL_ERP_OLTP`, `MODEL_DWH_PROD`) `Designer > Models` altına, `PROJ_PRJ_ETICARET_DWH.xml` dosyasını ise `Designer > Projects` altına **Import** ile içeri aktarın.
4. **Çalıştırma:** `PKG_ETICARET_DWH_MASTER` paketini çalıştırın; sonuçları `Operator` sekmesinden, `DWH_PROD.DWH_ETL_LOG` tablosundan ve oluşan `hatali_siparisler_raporu.csv` dosyasından izleyin.
