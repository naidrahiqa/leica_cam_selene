# Leica Camera 6.0 (MiuiCamera) — Root Module untuk selene

Modul root untuk memasang **Leica Camera / MiuiCamera** (`com.android.camera`,
versi `6.0.001240.1`) sebagai aplikasi sistem (`priv-app`) di ROM arm64 yang
**belum** punya Leica Camera bawaan.

Tujuan utama: satu file zip yang bisa dipakai di Magisk, KernelSU, dan APatch,
dengan installer yang mendeteksi kondisi ROM sebelum menimpa apa pun.

**Status (Des 2026, selene / Redmi 10, LineageOS 23 / Android 16):**

- aplikasi terbuka dan preview jalan;
- jepret foto **tidak lagi reboot**, JPG tersimpan (86 KB dan 158 KB terbukti);
- proses **bisa crash setelah menyimpan** karena algoritma MIA vendor tidak
  cocok dengan APK 6.0 — lihat bagian 7 dan 8;
- **mode video belum berfungsi** di 6.0.

Untuk pemakaian sehari-hari di selene, pakai modul **5.0 v1.4.2** (id
`xiaomicamera`) yang foto dan video-nya jalan. Modul 6.0 ini id-nya
`leica_camera_portable`, jadi bisa dipasang/dilepas tanpa menimpa modul 5.0
(walau keduanya tetap tidak bisa aktif bersamaan).

---

## Isi paket

| Bagian | Keterangan |
|---|---|
| `apk/MiuiCamera.apk` | APK 6.0 terpatch MFNR, di-*re-sign* dengan AOSP platform test key (tidak disimpan di git) |
| `lib/arm64/*.so` | Native lib yang dimuat APK: algoup & mianode lineage-23.2, gui shim, dll |
| `hal/libmtkcam_hwnode.so` | Library HAL kamera MediaTek (opsional, **khusus perangkat**) |
| `system/priv-app/...` | APK + lib tujuan (dibuat saat install) |
| `system/etc/permissions/privapp-permissions-com.android.camera.xml` | Allowlist izin privileged untuk `com.android.camera` |
| `customize.sh` | Installer: deteksi root manager, mount module, konflik kamera, pemilihan path |
| `service.sh` | Setelah boot: grant permission, appops, battery whitelist, hidden-API policy |
| `uninstall.sh` | Bersihkan setting global dan data aplikasi saat modul dihapus |
| `config.prop` | Opsi installer (bisa juga lewat `/sdcard/leica-camera.conf`) |

---

## Rilis

| Rilis | Modul id | Package APK | Status |
|---|---|---|---|
| `v6.0.001240.1-selene` | `leica_camera_portable` | `com.android.camera` | Eksperimen: foto tersimpan, sesekali crash, video belum |
| `v1.4.2` (Leica 5.0) | `xiaomicamera` | `com.android.camera` | Stabil: foto + video |

Unduh zip dari halaman **Releases** repo ini. Rilis 6.0 ditandai *pre-release*
karena keterbatasan di atas; rilis 5.0 v1.4.2 adalah pilihan yang disarankan
untuk selene. Jangan pasang kedua modul sekaligus — paket Android-nya sama.

---

---

## Syarat

- Android 10+ (`minSdk 29`), **arm64-v8a** (APK hanya berisi `arm64-v8a`).
- Root manager: **Magisk**, **KernelSU**, atau **APatch**.
- ROM **tidak** sudah membawa Leica Camera / MiuiCamera.
- Ruang penyimpanan ± 300 MB saat install (APK 125 MB + ekstraksi).

Installer akan **berhenti** (abort) bila:

- ROM sudah punya kamera Leica (`resources.arsc` mengandung branding Leica),
  kecuali `FORCE_INSTALL=1`.
- `com.android.camera` terpasang sebagai aplikasi user di `/data/app`
  (harus di-uninstall dulu karena beda tanda tangan).
- Ada modul root lain yang sudah me-mount `com.android.camera` atau
  `libmtkcam_hwnode.so`, kecuali `FORCE_INSTALL=1`.
- ABI bukan arm64 / SDK < 29.

---

## Instalasi

1. Salin zip hasil build ke perangkat.
2. Buka aplikasi root manager:
   - **Magisk** → Modules → *Install from storage*.
   - **KernelSU** → Modules → *Install*.
   - **APatch** → Modules → *Install*.
3. Reboot.
4. Buka aplikasi **Camera** (ikon Leica/MiuiCamera).

Log installer: `/data/adb/leica_camera/install.log`
Log service: `/data/adb/leica_camera/service.log`

### Deteksi yang dilakukan installer

- Root manager & versi (Magisk / KernelSU / APatch).
- Backend mount (`overlayfs` vs magic mount) dan modul bantuan mount
  (mountify, meta-overlayfs, dsb.).
- Modul lain yang sudah menyediakan paket `com.android.camera`.
- Modul lain yang sudah me-mount `libmtkcam_hwnode.so`.
- Paket `com.android.camera` yang sudah ada (`pm path`, lalu scan
  `/system`, `/system_ext`, `/product`, `/my_product`, `/odm`).
- Apakah APK kamera yang ada adalah build Leica (abort) atau bukan (boleh
  diganti sesuai `REPLACE_EXISTING`).

Saat menimpa APK sistem yang sudah ada, modul memakai penanda `.replace` pada
direktori lamanya supaya APK stok benar-benar hilang dan tidak bentrok.

---

## Konfigurasi

Edit `config.prop` **sebelum** install, atau buat `/sdcard/leica-camera.conf`
(nilai di sini menang):

```sh
FORCE_INSTALL=0      # 1 = tetap install walau sudah ada Leica Camera
REPLACE_EXISTING=1   # 1 = ganti com.android.camera non-Leica
INSTALL_HAL=0        # 1 = mount libmtkcam_hwnode.so (BERISIKO)
GRANT_PERMISSIONS=1  # 1 = grant permission & appops setelah boot
HIDDEN_API_POLICY=1  # 1 = matikan pembatasan hidden API secara global
KEEP_USER_DATA=0     # 1 = simpan data aplikasi saat uninstall
```

Ubah nilai lalu install ulang modul.

---

## Catatan penting

### 1. APK sudah di-re-sign

APK asli bertanda tangan sertifikat MIUI Xiaomi **tapi rusak** (checksum
`AndroidManifest.xml` tidak cocok, APK Signature v3 gagal verifikasi). Karena
itu APK harus ditandatangani ulang. Build ini memakai **AOSP platform test
key** agar izin bertipe `signature` masih bisa diberikan di ROM yang dibangun
dengan test key (GSI/custom ROM). Di ROM dengan platform key sendiri, izin
tersebut tidak diberikan, tetapi izin `signature|privileged` tetap diberikan
lewat allowlist priv-app.

Konsekuensi: aplikasi tidak bisa di-update dari sumber resmi Xiaomi, dan
signature-nya berbeda dari ROM stok.

### 2. Bentrok paket `com.android.camera`

Kalau ROM sudah punya paket dengan nama itu (walau bukan Leica), modul akan
menggantinya (default) atau berhenti. Kalau terpasang sebagai aplikasi user,
uninstall dulu — Android menolak update lintas tanda tangan.

### 2b. Metamodule NoMount / metamount

Beberapa ROM memakai metamodule mount (mis. **NoMount**, mountify,
meta-overlayfs) yang menggantikan mount bawaan KernelSU/Magisk. Installer
mendeteksinya dan mencantumkannya di banner `Mount:`.

NoMount punya **safe mode** (`/data/adb/nomount/disable`). Selama flag itu ada,
NoMount melewati semua modul, jadi modul ini akan ter-install tapi tidak
muncul di `/system` setelah reboot. Modul menyertakan `post-fs-data.sh` yang
memuat dirinya sendiri lewat loader NoMount sebelum PackageManager memindai
`/system`, sehingga tetap aktif tanpa perlu mengubah setting global NoMount.
Kalau Anda memang ingin NoMount aktif untuk semua modul, hapus flag tersebut
(atau lewat WebUI NoMount) lalu reboot.

### 3. `libmtkcam_hwnode.so` sangat spesifik perangkat

File `.so` yang disertakan adalah node HAL kamera MediaTek lengkap
(`libmtkcam_*`, `libcameracustom.so`, `libion_mtk.so`,
`android.hardware.camera.device@3.2.so`). Ia **bukan** patch generik.
Memasangnya di perangkat/ROM lain bisa membuat kamera gagal atau bootloop.
Karena itu `INSTALL_HAL=0` secara default. Jika diaktifkan, installer
menyalin file stok ke `/data/adb/leica_camera/backup/` lebih dulu.

### 4. Hidden API

Kode MIUI melakukan refleksi ke API privat Android. Di ROM non-MIUI, kebijakan
hidden API default membuat refleksi gagal dan aplikasi bisa crash sebelum UI
kamera muncul. `service.sh` menyetel `hidden_api_policy=1` secara global
(berlaku untuk semua aplikasi). Ini trade-off keamanan; matikan lewat
`HIDDEN_API_POLICY=0` bila tidak diperlukan.

### 5. Profil perangkat

Analisis dex menunjukkan APK ini mencoba memuat profil perangkat `"marble"`
(Xiaomi 15 Ultra) secara hardcoded, tetapi hash string tersebut tidak ada di
tabel decode internal, sehingga `Class.forName` gagal dan aplikasi memakai
profil generik `device_common`. Artinya APK ini relatif netral terhadap
perangkat — tetapi juga berarti fitur eksklusif perangkat tertentu tidak akan
aktif.

---

### 6. Patch MFNR wajib untuk MT6768 (selene)

MT6768 tidak punya blok **MFB** sama sekali. Aplikasi tetap meminta hardware
MFNR, HAL menunggu MFB yang tidak pernah selesai, lalu **kernel panic (reboot)**
saat foto diambil. Patch memaksa nilai di `MiCameraCompatBaseImpl`:

```
applyMfnr           -> false   (hardware MFB mati)
applySwMfnr         -> true    (software MFNR nyala)
applySuperNightMfnr -> false   (super-night MFB mati)
```

APK di `module/apk/MiuiCamera.apk` **sudah** berisi patch ini. Untuk APK sumber
baru, jalankan:

```sh
./tools/fetch-tools.sh
./tools/patch-night.sh MiuiCamera.apk
cp MiuiCamera-selene.apk module/apk/MiuiCamera.apk
```

### 7. Dua modul, dua id

| Modul | id | Package APK | Status di selene |
|---|---|---|---|
| 6.0 (repo ini) | `leica_camera_portable` | `com.android.camera` | Eksperimen: foto tersimpan, video belum |
| 5.0 v1.4.2 | `xiaomicamera` | `com.android.camera` | Stabil: foto + video jalan |

Keduanya memakai package Android yang sama, jadi **hanya satu yang bisa aktif**
dalam satu waktu. Id modul dibuat berbeda supaya bisa dipasang/dilepas tanpa
saling menimpa dan mudah dibedakan di root manager.

### 8. Kenapa video belum jalan di 6.0

APK 6.0 memakai arsitektur algoritma HyperOS: `libmialgoengine.so` +
`libmialgoengine2.so` + service HIDL `vendor.xiaomi.hardware.campostproc@1.0`.
Vendor selene masih MIUI 14 (`V14.0.7.0`), yang menjalankan post-processing
**in-process** lewat `libmialgoengine` lama dan tidak punya service tersebut.

Yang terjadi:

- engine lama dipakai → `MiaFrame` beda layout → crash di
  `VendorMetadataParser::allocateCopyMetadata` **setelah** foto tersimpan;
- engine baru butuh service `campostproc` yang tidak ada → init gagal.

Karena jalur video juga melewati MIA, video ikut gagal. Solusi tuntas butuh
vendor HyperOS, bukan sekadar modul.

---

## Keterbatasan / ekspektasi

- Ini **port**, bukan kamera resmi untuk ROM Anda. Fitur yang bergantung pada
  framework MIUI, HAL Xiaomi, galeri MIUI, atau algoritma vendor tertentu bisa
  tidak berfungsi.
- Status runtime di selene (Des 2026, LineageOS 23 / Android 16, vendor MIUI 14):
  - aplikasi terbuka, preview jalan, izin kamera normal;
  - jepret foto **tidak reboot** dan file JPG tersimpan;
  - proses bisa crash setelah menyimpan (lihat bagian 8);
  - **mode video belum berfungsi**.
- Jangan gunakan di ROM yang sudah punya Leica Camera — tidak ada gunanya dan
  berisiko konflik.

---

## Build

Repo tidak menyimpan APK (± 125 MB). Untuk membangun zip dari source:

```sh
# 1. APK 6.0 asli -> patch MFNR -> sign platform key
./tools/fetch-tools.sh                    # unduh apktool
./tools/patch-night.sh MiuiCamera.apk     # decode, patch, rebuild, sign, verify
mkdir -p module/apk
cp MiuiCamera-selene.apk module/apk/MiuiCamera.apk

# 2. bungkus zip modul
./build.sh
```

`build.sh` memakai `module/apk/MiuiCamera.apk` bila sudah ada dan tanda
tangannya valid. Opsi:

```sh
./build.sh --no-hal        # tanpa payload libmtkcam_hwnode.so
./build.sh --force-resign  # paksa tanda tangan ulang dari APK sumber
```

Output: `out/leica_camera_portable-6.0.001240.1.zip` (+ `.sha256`).

Build membutuhkan `java`, `zipalign`, `apksigner`, `python3`, dan `openssl`.
Kunci penandatangan disimpan di `keys/` (tidak ikut di-zip): AOSP platform test
key diunduh sekali; jika gagal, build membuat kunci lokal dan memberi
peringatan. `patch-night.sh` juga mengunduh kunci yang sama bila `keys/` kosong.

---

## Uninstall

Hapus modul dari aplikasi root manager, lalu reboot. `uninstall.sh` akan:

- menghapus setting `hidden_api_policy` global,
- menghapus data aplikasi `com.android.camera` (kecuali `KEEP_USER_DATA=1`),
- membiarkan log dan backup HAL di `/data/adb/leica_camera/`.

APK sistem akan hilang setelah mount modul dilepas dan reboot.
