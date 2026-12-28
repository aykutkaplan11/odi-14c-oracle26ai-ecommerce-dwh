-- ============================================================================
-- TEST SENARYOLARI
-- Ön koşul: 01_setup_and_seed.sql çalıştırılmış ve PKG_ORCHESTRATOR_PROD paketi
--           bir kez çalıştırılarak ilk yükleme tamamlanmış olmalıdır.
-- Kaynak değişiklikleri ERP_OLTP, kontrol sorguları DWH_PROD kullanıcısıyla çalıştırılır.
-- ============================================================================

-- 0. İLK YÜKLEME KONTROLÜ
-- Beklenen: DIM_MUSTERI 500, DIM_URUN 50, FACT 9990, HATALI 10
SELECT (SELECT COUNT(*) FROM DWH_PROD.DIM_MUSTERI)               DIM_MUSTERI,
       (SELECT COUNT(*) FROM DWH_PROD.DIM_URUN)                  DIM_URUN,
       (SELECT COUNT(*) FROM DWH_PROD.FACT_SATIS_PERFORMANS)     FACT,
       (SELECT COUNT(*) FROM DWH_PROD.E$_FACT_SATIS_PERFORMANS)  HATALI
FROM   DUAL;

-- Sipariş kaybı veya tekrarı var mı? Beklenen: üç değer de 9990
SELECT COUNT(*)                   TOPLAM,
       COUNT(DISTINCT SIPARIS_ID) SIPARIS,
       COUNT(MUSTERI_SK)          SK_DOLU
FROM   DWH_PROD.FACT_SATIS_PERFORMANS;


-- 1. SCD TİP 2: MÜŞTERİ ŞEHİR DEĞİŞTİRİYOR
UPDATE ERP_OLTP.MUSTERILER
SET    SEHIR = 'Eskisehir'
WHERE  MUSTERI_ID = 1;
COMMIT;

-- >> ODI: MAP_DIM_MUSTERI çalıştırılır.

-- Beklenen: 2 satır. ANKARA kapatılmış (AKTIF_MI = 0), yeni şehir güncel (AKTIF_MI = 1)
SELECT MUSTERI_SK, MUSTERI_ID, TEMIZ_SEHIR, BASLANGIC_TARIHI, BITIS_TARIHI, AKTIF_MI
FROM   DWH_PROD.DIM_MUSTERI
WHERE  MUSTERI_ID = 1
ORDER  BY MUSTERI_SK;


-- 2. FACT KAYDI DOĞRU MÜŞTERİ DÖNEMİNE BAĞLANIYOR MU?
INSERT INTO ERP_OLTP.SIPARISLER
  (SIPARIS_ID, MUSTERI_ID, URUN_ID, SIPARIS_TARIHI, ADET, INDIRIM_ORANI, DURUM)
VALUES
  (10001, 1, 1, SYSDATE, 2, 0, 'TAMAMLANDI');
COMMIT;

-- >> ODI: MAP_FACT_SATIS_PERFORMANS çalıştırılır.

-- Beklenen: eski 10 sipariş ANKARA kaydında, yeni 1 sipariş güncel kayıtta
SELECT D.MUSTERI_SK, D.TEMIZ_SEHIR, D.AKTIF_MI,
       COUNT(F.SIPARIS_ID) SIPARIS_SAYISI
FROM   DWH_PROD.DIM_MUSTERI D
LEFT   JOIN DWH_PROD.FACT_SATIS_PERFORMANS F ON F.MUSTERI_SK = D.MUSTERI_SK
WHERE  D.MUSTERI_ID = 1
GROUP  BY D.MUSTERI_SK, D.TEMIZ_SEHIR, D.AKTIF_MI
ORDER  BY D.MUSTERI_SK;


-- 3. MERGE: YALNIZCA DEĞİŞEN ÜRÜN GÜNCELLENİYOR MU?
UPDATE ERP_OLTP.URUNLER
SET    LISTE_FIYATI = 250
WHERE  URUN_ID = 1;
COMMIT;

-- >> ODI: MAP_DIM_URUN çalıştırılır.

-- Beklenen: 1 numaralı ürünün BIRIM_KAR değeri 125 ve tarihi yeni; 2 ve 3 değişmemiş
SELECT URUN_ID, BIRIM_KAR,
       TO_CHAR(GUNCELLEME_TARIHI, 'DD-MM-YYYY HH24:MI:SS') GUNCELLEME
FROM   DWH_PROD.DIM_URUN
WHERE  URUN_ID IN (1, 2, 3)
ORDER  BY URUN_ID;


-- 4. ARTIMLI YÜKLEME: YALNIZCA YENİ VE DEĞİŞEN SİPARİŞLER
-- Bir sonraki yüklemede işlenecek sipariş sayısı (mapping'deki filtrenin aynısı).
-- Değişiklik yokken beklenen: 10 (fact'e giremeyen, adedi negatif siparişler)
SELECT COUNT(*) ISLENECEK
FROM   ERP_OLTP.SIPARISLER S
WHERE  S.SON_GUNCELLEME >
         (SELECT NVL(MAX(F.KAYNAK_GUNCELLEME), DATE '1900-01-01')
          FROM   DWH_PROD.FACT_SATIS_PERFORMANS F)
   OR  NOT EXISTS
         (SELECT 1
          FROM   DWH_PROD.FACT_SATIS_PERFORMANS F
          WHERE  F.SIPARIS_ID = S.SIPARIS_ID);

-- Eski bir sipariş iptal edilir, yeni bir sipariş eklenir.
UPDATE ERP_OLTP.SIPARISLER
SET    DURUM = 'IPTAL',
       SON_GUNCELLEME = SYSDATE
WHERE  SIPARIS_ID = 1;

INSERT INTO ERP_OLTP.SIPARISLER
  (SIPARIS_ID, MUSTERI_ID, URUN_ID, SIPARIS_TARIHI, ADET, INDIRIM_ORANI, DURUM)
VALUES
  (10002, 2, 2, SYSDATE, 3, 0, 'TAMAMLANDI');
COMMIT;

-- >> ODI: MAP_FACT_SATIS_PERFORMANS çalıştırılır.

-- Beklenen: 1 iptal ve net ciro 0; 10002 eklendi; ikisinin yükleme saati yeni.
--           2 değişmedi, yükleme saati eski.
SELECT SIPARIS_ID, SIPARIS_DURUMU, ADET, KDV_DAHIL_NET_CIRO,
       TO_CHAR(ETL_YUKLEME_TARIHI, 'DD-MM-YYYY HH24:MI:SS') YUKLEME
FROM   DWH_PROD.FACT_SATIS_PERFORMANS
WHERE  SIPARIS_ID IN (1, 2, 10002)
ORDER  BY SIPARIS_ID;


-- 5. HATA YOLU: YÜKLEME ORTADA DURURSA
-- Tablonun adı geçici olarak değiştirilir, fact yüklemesi hata verir.
ALTER TABLE ERP_OLTP.KARGO_LOJISTIK RENAME TO KARGO_LOJISTIK_TEST;

-- >> ODI: PKG_ORCHESTRATOR_PROD çalıştırılır. Beklenen: paket kırmızı biter,
--         aşağıdaki log sorgusunun ilk satırında DURUM = ERROR görünür.

-- Test bitince tablo adı mutlaka geri alınır:
ALTER TABLE ERP_OLTP.KARGO_LOJISTIK_TEST RENAME TO KARGO_LOJISTIK;


-- 6. LOG KAYDI
SELECT LOG_ID, OTURUM_NO, ADIM_ADI, ISLENEN_SATIR, HATALI_SATIR, SURE_SANIYE, DURUM,
       TO_CHAR(LOG_TARIHI, 'DD-MM-YYYY HH24:MI:SS') LOG_ZAMANI
FROM   DWH_PROD.DWH_ETL_LOG
ORDER  BY LOG_ID DESC
FETCH  FIRST 3 ROWS ONLY;
