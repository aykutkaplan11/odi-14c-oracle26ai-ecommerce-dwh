<div align="center">

# 🚀 E-Ticaret & Lojistik Kurumsal Veri Ambarı (v2.0)

`🗄️ Oracle AI Database 26ai` • `⚙️ Oracle Data Integrator 14c` • `⭐ Star Schema ELT` • `🛡️ CKM Data Quality & Audit`

**Oracle Data Integrator 14c ve Oracle AI Database 26ai üzerinde Set-Based ELT mimarisiyle tasarlanan; SCD Tip 2, CKM hata izolasyonu, otomatik CSV raporlama ve senkron senaryo orkestrasyonu içeren uçtan uca kurumsal veri ambarı projesi.**

</div>

---

## 📌 Proje Özeti ve Mimari Yaklaşım

Bu projede, klasik ETL araçlarının ara katman sunucularında (staging engine) oluşturduğu darboğazları ortadan kaldırmak için **ELT (Extract, Load, Transform)** yaklaşımı benimsenmiştir. Tüm veri temizleme, birleştirme (join), zenginleştirme ve iş kuralları doğrudan **Oracle AI Database 26ai** SQL motoru üzerinde Set-Based olarak çalıştırılır.

* **En Az Yetki İlkesi (Least Privilege):** `ERP_OLTP` (kaynak) ve `DWH_PROD` (hedef) şemalarına `DBA` yetkisi verilmeden yalnızca gerekli tablo, sekans ve oturum yetkileri tanımlanmıştır.
* **Üretim Seviyesi Orkestrasyon (v2.0):** Geliştirme paketi (`PKG_ETICARET_DWH_MASTER`) derlenerek versiyonlu bir **ODI Senaryosuna (`Version 001`)** dönüştürülmüş ve üst seviye bir orkestratör paket (`PKG_ORCHESTRATOR_PROD`) üzerinden `-SYNC_MODE=1` parametresiyle senkron şekilde tetiklenmiştir.

---

## 🏗 Uçtan Uca Sistem Mimarisi

```mermaid
flowchart LR
    subgraph OLTP ["1. Kaynak Katman (ERP_OLTP)"]
        T1[(MUSTERILER)]
        T2[(URUNLER)]
        T3[(SIPARISLER)]
        T4[(KARGO_LOJISTIK)]
    end

    subgraph ODI ["2. ODI 14c Orkestrasyon & ELT Motoru"]
        ORCH[PKG_ORCHESTRATOR_PROD<br/>OdiStartScen SYNC_MODE=1]
        M1[1. MAP_DIM_MUSTERI<br/>SCD Tip 2]
        M2[2. MAP_DIM_URUN<br/>Incremental Merge]
        M3[3. MAP_FACT_SATIS_PERFORMANS<br/>Join & Finansal Kurallar]
        P1[4. PRC_ETL_AUDIT_LOG<br/>odiRef API]
        P2[5. EXPORT_CKM_HATALI_SIPARISLER<br/>OdiSqlUnload]
        ORCH --> M1 --> M2 --> M3 --> P1 --> P2
    end

    subgraph DWH ["3. Hedef Veri Ambarı & Denetim (DWH_PROD)"]
        D1[(DIM_MUSTERI)]
        D2[(DIM_URUN)]
        F1[(FACT_SATIS_PERFORMANS)]
        E1[(E$_FACT_SATIS_PERFORMANS)]
        L1[(DWH_ETL_LOG)]
        CSV[hatali_siparisler_raporu.csv]
    end

    T1 --> M1 --> D1
    T2 --> M2 --> D2
    T3 & T4 --> M3
    M3 -->|Geçerli 10.540 Kayıt| F1
    M3 -->|CKM Kural İhlali: 10 Kayıt| E1
    P1 --> L1
    E1 --> P2 --> CSV
```

---

## 🗂 Veri Modeli (Star Schema) ve Tablo Yapısı

Kaynak sistemdeki 4 ilişkisel tablo (`ERP_OLTP`), hedef veri ambarında (`DWH_PROD`) analitik sorgulara uygun **Yıldız Şema (Star Schema)** yapısına dönüştürülmüştür:

| Katman | Tablo Adı | Rol / Tip | Öne Çıkan Özellikler ve Dönüşüm Kuralları |
| :--- | :--- | :--- | :--- |
| **Kaynak** | `ERP_OLTP.MUSTERILER` | OLTP Kaynak | 500 müşteri kaydı; kasıtlı boşluklu/küçük harfli şehir adları ve `NULL` değerler içerir. |
| **Kaynak** | `ERP_OLTP.URUNLER` | OLTP Kaynak | 50 ürün kaydı; kategori, marka, birim maliyet ve liste fiyatı bilgilerini tutar. |
| **Kaynak** | `ERP_OLTP.SIPARISLER` | OLTP Kaynak | 10.000 sipariş kaydı; `TAMAMLANDI`, `KARGODA`, `IPTAL` statüleri ve 10 adet negatif (`-2`) hatalı sipariş içerir. |
| **Kaynak** | `ERP_OLTP.KARGO_LOJISTIK` | OLTP Kaynak | Sipariş bazlı kargo firması, teslimat süresi ve kargo maliyeti verilerini barındırır. |
| **Hedef** | `DWH_PROD.DIM_MUSTERI` | Dimension (SCD Tip 2) | `MUSTERI_SK` (Surrogate Key), `BASLANGIC_TARIHI`, `BITIS_TARIHI` ve `AKTIF_MI` kolonlarıyla geçmişe dönük tarihçe tutar. |
| **Hedef** | `DWH_PROD.DIM_URUN` | Dimension (Tip 1) | Ürün ana verilerini tekilleştirerek günceller (*IKM Oracle Incremental Update*). |
| **Hedef** | `DWH_PROD.FACT_SATIS_PERFORMANS` | Fact Tablosu | Sipariş ve kargo tablolarını birleştirir; kâr marjı, %20 KDV dahil net ciro ve teslimat performansını saklar. |
| **Denetim** | `DWH_PROD.E$_FACT_SATIS_PERFORMANS` | CKM Error Table | Veri kalitesi kurallarına takılan hatalı kayıtları ana tabloyu bozmadan izole eder. |
| **Denetim** | `DWH_PROD.DWH_ETL_LOG` | Audit Log Tablosu | Her çalışmada oturum no, işlenen/hatalı satır sayıları ve çalışma süresini (`odiRef` API ile) kaydeder. |

---

## ⚙️ Uygulanan Veri Kalitesi ve İş Kuralları

1. **SCD Tip 2 (Slowly Changing Dimension) Tarihçe Yönetimi:** Müşterinin şehir veya segment bilgisi değiştiğinde eski kayıt `AKTIF_MI = 'H'` ve `BITIS_TARIHI = SYSDATE` olarak kapatılır; yeni kayıt `AKTIF_MI = 'E'` ile eklenir.
2. **Türkçe Karakter ve Metin Normalizasyonu:** Şehir ve isim alanlarındaki baş/son boşluklar `TRIM` ile temizlenir, `NLS_SORT=XTURKISH` parametresiyle Türkçe karakter duyarlı büyük harf dönüşümü yapılır ve boş şehirler `BILINMIYOR` olarak standartlaştırılır.
3. **Segment Zenginleştirme:** Kaynaktaki ham kodlar analitik etiketlere dönüştürülür (`VIP` → *Özel Kurumsal Müşteri*, `STANDART` → *Bireysel Müşteri*).
4. **Finansal Hesaplama & İptal Filtresi:** Birim kâr marjı ve %20 KDV dahil net ciro hesaplanırken, `DURUM = 'IPTAL'` olan siparişlerin net ciroya yansıması (`0` olarak atanarak) engellenir.
5. **CKM (Check Knowledge Module) Hata İzolasyonu:** `ADET > 0` kısıtını ihlal eden 10 adet negatif sipariş (`-2` adetli) CKM Oracle tarafından otomatik yakalanarak `E$_FACT_SATIS_PERFORMANS` tablosuna aktarılır ve akış kesintiye uğramadan devam eder.
6. **Otomatik Audit Log & CSV Raporlama:** Akış sonunda `PRC_ETL_AUDIT_LOG` prosedürü çalışma metriklerini veritabanına yazar; `EXPORT_CKM_HATALI_SIPARISLER` adımı ise `OdiSqlUnload` aracıyla hatalı kayıtları `hatali_siparisler_raporu.csv` dosyasına döker.

---

## 📊 Çalıştırma Kanıtları ve Ekran Görüntüleri

<details open>
<summary><b>1. Orkestratör Senaryo Çalışması (PKG_ORCHESTRATOR_PROD → SYNC_MODE=1)</b></summary>
<br>
<p>Üst orkestratör paketin derlenen alt senaryoyu senkron tetiklemesi ve 10.540 geçerli kayıt + 10 CKM hatasını 2 saniyede işlemesinin Operator özeti:</p>
<img src="orchestrator_scen_run.png" alt="Orkestratör Senaryo Sonucu" width="100%">
</details>

<details open>
<summary><b>2. ODI Studio Proje Hiyerarşisi ve 5 Adımlı Paket Tasarımı</b></summary>
<br>
<p>Sol ağaçta <code>PKG_ORCHESTRATOR_PROD</code> (<code>OdiStartScen 1</code>) ile <code>PKG_ETICARET_DWH_MASTER</code> yapısı, sağ tuvalde ise 5 adımlı uçtan uca akış:</p>
<img src="designer_project_tree.png" alt="ODI Proje Hiyerarşisi ve Paket Akışı" width="100%">
<br><br>
<p>Paket içi adımların detaylı görünümü (<code>MAP_DIM_MUSTERI</code> → <code>MAP_DIM_URUN</code> → <code>MAP_FACT_SATIS_PERFORMANS</code> → <code>PRC_ETL_AUDIT_LOG</code> → <code>EXPORT_CKM_HATALI_SIPARISLER</code>):</p>
<img src="package_orchestration.png" alt="Paket Orkestrasyonu" width="100%">
</details>

<details open>
<summary><b>3. CKM Hata Yakalama, Audit Log ve Otomatik CSV Çıktısı</b></summary>
<br>
<p>Veri kalitesi kuralına takılan 10 kaydın <code>E\$_FACT_SATIS_PERFORMANS</code> tablosuna ayrılması, <code>DWH_ETL_LOG</code> kaydı ve üretilen CSV raporu:</p>
<img src="v2_pipeline_audit_csv.png" alt="Audit ve CSV Raporu" width="100%">
</details>

<details open>
<summary><b>4. İlk Yükleme (Initial Load) ve Tekrar Çalıştırma (Idempotency) Testleri</b></summary>
<br>
<p><b>İlk Yükleme:</b> Tüm kaynak verilerin hedef yıldız şemaya aktarılması:</p>
<img src="operator_execution_result.png" alt="İlk Yükleme Sonucu" width="100%">
<br><br>
<p><b>Idempotency Testi:</b> Kaynakta değişiklik yokken paket tekrar çalıştırıldığında <code>0 Insert / 0 Update</code> ile veri tekrarı oluşmadığının kanıtı:</p>
<img src="operator_idempotent_run.png" alt="Tekrar Çalıştırma Testi" width="100%">
</details>

---

## 📁 Depo Dosya Yapısı

```text
odi-14c-oracle26ai-ecommerce-dwh/
├── 01_setup_and_seed.sql          # ERP_OLTP & DWH_PROD şemaları, tablolar ve 10.550 satırlık kirli/temiz test verisi
├── MOD_MODEL_ERP_OLTP.xml         # ODI 14c kaynak veri modeli (Reverse Engineered)
├── MOD_MODEL_DWH_PROD.xml         # ODI 14c hedef Yıldız Şema veri modeli ve CKM kısıtları
├── PROJ_PRJ_ETICARET_DWH.xml      # Tüm Mapping, Procedure, Package ve Scenario tanımlarını içeren ODI projesi
├── hatali_siparisler_raporu.csv   # CKM tarafından yakalanıp OdiSqlUnload ile dışa aktarılan örnek hata raporu
├── designer_project_tree.png      # ODI Designer proje ağacı ve orkestratör hiyerarşisi
├── package_orchestration.png      # 5 adımlı master paket akışı
├── orchestrator_scen_run.png      # Senkron senaryo çalıştırma özeti
├── v2_pipeline_audit_csv.png      # CKM hata tablosu, Audit Log ve CSV çıktısı
├── operator_execution_result.png  # İlk yükleme (Initial Load) Operator kanıtı
└── operator_idempotent_run.png    # Idempotent (tekrar çalıştırma) test kanıtı
```

---

## 🛠 Kurulum ve Çalıştırma Adımları

1. **Veritabanı ve Test Verisi Kurulumu:** `01_setup_and_seed.sql` betiğini Oracle 26ai (`FREEPDB1`) üzerinde `SYS` veya yetkili kullanıcı ile çalıştırarak şemaları ve 10.550 satırlık veri setini oluşturun.
2. **ODI Topology Yapılandırması:** *Topology* sekmesinde `DS_ORACLE_26AI` veri sunucusunu tanımlayın; `LS_ERP_OLTP` ve `LS_DWH_PROD` mantıksal şemalarını ilgili fiziksel şemalara bağlayın.
3. **Model ve Proje İçe Aktarma (Import):**
   * *Designer → Models* altından `MOD_MODEL_ERP_OLTP.xml` ve `MOD_MODEL_DWH_PROD.xml` dosyalarını içe aktarın.
   * *Designer → Projects* altından `PROJ_PRJ_ETICARET_DWH.xml` dosyasını içe aktarın.
4. **Senaryo Üretimi ve Çalıştırma:** `PKG_ETICARET_DWH_MASTER` paketinden senaryo oluşturun (`Version 001`), ardından `PKG_ORCHESTRATOR_PROD` paketini çalıştırıp sonuçları *Operator* sekmesinden ve `DWH_ETL_LOG` tablosundan doğrulayın.
