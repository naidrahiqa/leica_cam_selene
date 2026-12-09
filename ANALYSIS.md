# Analisis — Leica Camera 6.0.001240.1 di selene

Hasil analisis statis artefak ditambah pengujian runtime di perangkat fisik.

Lingkungan uji:

- Redmi 10 (`selene`, model `21061119AG`), SoC MediaTek **MT6768**, arm64
- LineageOS 23 / Android 16 (SDK 36)
- Vendor MIUI 14 (`V14.0.7.0.TKUMIXM`)
- KernelSU `4.2.0-rc3`, metamodule **NoMount** v2.3.1
- Serial `65cb03c00702`

## Artefak

| Berkas | Ukuran | SHA-256 |
|---|---|---|
| `MiuiCamera (1).apk` (asli) | 129.998.538 | `63bf9b141b790d1da18ecb361d8c04ac85bf732e50c83520f9d79d29fc75ddad` |
| APK terpatch + platform-signed | 130.665.038 | `d4bb2a07f10b4acff28bdde7e0ac9feb4f1e0a20ee3c91105126b49b8da12291` |
| `libcamera_algoup_jni.xiaomi.so` (lineage-23.2) | 144.137 | `ba7ea874b0f24fe69b931510ae413ce8c007c5fa8f8640e9ea1be87bef606552` |
| `libcamera_mianode_jni.xiaomi.so` (lineage-23.2) | 148.201 | `69761c53138c4baff27f2381f0e47463309ca39fed8d70e6a3eaa8994b75c93d` |
| `libgui_shim_miuicamera.so` (shim) | 1.832 | `e281e0bc93342437b862e50b9b184a3bac9c25a392269af5b2de0157428a0814` |
| `libmtkcam_hwnode.so` (opsional) | 2.748.016 | `4417444f25a263cc5fd3bf0b97cd2bc0c1b47c595ebb263aa769c6223f44101c` |

## APK

- Package `com.android.camera`, `versionName` **6.0.001240.1**,
  `versionCode` 700012401
- `minSdk` 29 (Android 10), `targetSdk` 34 (Android 14)
- Native library di dalam APK: hanya `arm64-v8a`
- 6 file dex, 67 deklarasi `uses-permission` unik
- Allowlist priv-app berisi 67 izin `signature|privileged`
- Permission runtime penting: `CAMERA`, `RECORD_AUDIO`, akses media

### Tanda tangan

APK asli bertanda tangan sertifikat MIUI Xiaomi, tetapi **rusak**:

- `jarsigner -verify`: `SHA-256 digest error for AndroidManifest.xml`
- `apksigner verify`: `APK Signature Scheme v3 ... CHUNKED_SHA256 digest
  mismatch`

Karena itu APK di-repack dan ditandatangani ulang dengan **AOSP platform test
key**. Sertifikat hasil sign:

```
SHA-256 c8a2e9bccf597c2fb6dc66bee293fc13f2fc47ec77bc6b2b0d52c11f51192ab8
```

Dengan kunci ini izin bertipe `signature` masih bisa diberikan di ROM yang
dibangun dengan test key; izin `signature|privileged` tetap diberikan lewat
allowlist priv-app. Aplikasi tidak bisa di-update dari sumber resmi Xiaomi.

## Penyebab reboot saat foto: MFB / CMDQ di MT6768

Gejala: aplikasi membuka preview normal, tetapi begitu tombol jepret ditekan
perangkat **reboot**, bukan aplikasi yang crash.

Ramoops / pstore menunjukkan:

```
Unable to handle kernel NULL pointer dereference
cmdq_core_dump_error_buffer+0x1dc
cmdq_thread_handle_timeout_work
[CMDQ][WARN] thread 11, task_count 4 ...
```

Dump register CMDQ berisi register `mfb`. Artinya aplikasi meminta **hardware
MFNR** dan HAL menunggu blok **MFB** yang tidak ada di MT6768. Command queue
tidak pernah selesai, timeout, lalu kernel panic.

### Patch MFNR

Patch dilakukan di titik penulisan tag, bukan di pembaca tag, sehingga berlaku
untuk semua mode. Tiga method di
`com/android/camera/compat/MiCameraCompatBaseImpl.smali` dipaksa:

| Method | Nilai |
|---|---|
| `applyMfnr` | `false` — hardware MFB mati |
| `applySwMfnr` | `true` — software MFNR nyala |
| `applySuperNightMfnr` | `false` — super-night MFB mati |

Verifikasi bytecode setelah rebuild:

```
applySwMfnr           const/4 v4, #int 1
applyMfnr             const/4 v4, #int 0
applySuperNightMfnr   const/4 v4, #int 0
```

Hasil uji: jepret tidak lagi reboot. Foto tersimpan ke
`/sdcard/DCIM/Camera`.

Catatan: log Java tetap mencetak
`isMfnrNeeded -> getThresholdZoom is null, and mfnrNeeded: true`. Ini normal —
patch bekerja pada nilai yang ditulis ke tag, bukan pada keputusan Java.

`MiCameraCompatMtkImpl` tidak meng-override ketiga method tersebut, jadi patch
di base class efektif untuk perangkat MTK.

## Native library

APK memanggil `System.loadLibrary("camera_algoup_jni.xiaomi")` dan
`System.loadLibrary("camera_mianode_jni.xiaomi")`, sehingga library harus ada di
`<codePath>/lib/arm64`, bukan di dalam APK.

Modul membawa library dari **lineage-23.2 (Android 16)** untuk perangkat
`cupid`:

- `libcamera_algoup_jni.xiaomi.so`
- `libcamera_mianode_jni.xiaomi.so`

Dependensi `DT_NEEDED` algoup A16:

```
libgui_shim_miuicamera.so libandroid.so libandroid_runtime.so libbase.so
libbinder.so libcamera_client.so libcamera_metadata.so libcutils.so libgui.so
liblog.so libmedia_jni_utils.so libnativehelper.so libnativewindow.so libui.so
libutils.so libvndksupport.so android.hidl.token@1.0-utils.so libc++.so ...
```

`libgui_shim_miuicamera.so` adalah shim kecil buatan sendiri yang menyediakan
satu simbol yang hilang di `libgui` Android 16:

```
_ZN7android18BnProducerListener16onBufferDetachedEi  ->  ret
```

Tanpa shim, algoup gagal load (`UnsatisfiedLinkError`), lalu crash pada
`BnInterface<IProducerListener>::queryLocalInterface`.

`libcamera_mianode_jni.xiaomi.so` juga membutuhkan `libxml2.so` dari ROM.
Keberadaannya belum diverifikasi terpisah karena perangkat sering terputus saat
pengujian.

## Masalah tersisa: MIA (mialgo) tidak cocok

Setelah MFNR dimatikan, foto tersimpan tetapi proses **crash setelahnya**:

```
signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x...00000050
#00 libcamera_metadata.so  get_camera_metadata_size
#01 libcamera_algoup_jni.xiaomi.so
    VendorMetadataParser::allocateCopyMetadata(void*)
#02 /vendor/lib64/libmialgoengine.so
    mialgo::MiaImage::MiaImage(mialgo::MiaFrame*)
#03 /vendor/lib64/libmialgoengine.so
    mialgo::MiaSession::processFrame(mialgo::MiaFrame*)
#04 /vendor/lib64/libmialgoengine.so  MIAProcessFrame
#05 libcamera_algoup_jni.xiaomi.so
    Java_com_xiaomi_engine_MiCamAlgoInterfaceJNI_processFrame
```

Penyebabnya:

1. `libcamera_algoup_jni` A16 memuat engine lewat **path absolut**
   `/vendor/lib64/libmialgoengine.so`.
2. Vendor selene masih MIUI 14 (`libmialgoengine.so` versi lama). Struct
   `mialgo::MiaFrame` / metadata di APK 6.0 (HyperOS) berbeda layout.
3. Engine lama membaca pointer metadata dari struct baru sebagai sampah →
   `get_camera_metadata_size` membaca alamat invalid → SIGSEGV.

Urutan yang teramati: JPEG **sudah tersimpan** (86.355 B dan 158.767 B pada dua
uji), lalu proses mati. Jadi kehilangan data tidak terjadi, tetapi aplikasi
menutup diri setelah jepret.

### Percobaan engine HyperOS

Engine baru memakai arsitektur berbeda:

- `libmialgoengine.so` (wrapper `MiPostProcServiceIntf`)
- `libmialgoengine2.so`
- `libcom.xiaomi.pluginutils.so`
- `libmicampostproc_client.so`
- service HIDL `vendor.xiaomi.hardware.campostproc@1.0`

Uji dengan menaruh set tersebut di `/system/lib64` dan mengubah string path di
algoup (`/vendor/` → `/system/`, panjang sama) gagal pada init:

```
java.lang.RuntimeException: open libmicampostproc_client.so failed!
  at com.xiaomi.engine.MiCamAlgoInterfaceJNI.init(Native Method)
```

Service `campostproc` tidak ada di vendor selene, jadi engine baru tidak bisa
dipakai penuh. Ini bukan masalah path atau izin SELinux — service-nya memang
tidak disediakan vendor MIUI 14.

### Percobaan menolak metadata rusak

`VendorMetadataParser::allocateCopyMetadata` dipatch menjadi `mov x0, xzr; ret`
(return null) agar engine tidak membaca pointer rusak. Uji tidak stabil: proses
tetap mati, kadang sebelum sempat mengambil foto. Pendekatan ini tidak dipakai.

## Video

Jalur video juga melewati MIA, sehingga terkena masalah yang sama. Pada uji
6.0, mode video belum menghasilkan file yang bisa dipakai.

Sebagai pembanding, perekaman 1080p H.264 + AAC di ROM yang sama berhasil
(3,95 detik, frame asli). Artinya codec/encoder ROM tidak bermasalah; yang gagal
adalah pipeline kamera 6.0.

## Perilaku modul di selene

- APK dipasang sebagai `priv-app/MiuiCamera` dengan package
  `com.android.camera`; allowlist priv-app 67 izin ikut dipasang.
- NoMount dalam **safe mode** (`/data/adb/nomount/disable`). Modul memuat
  dirinya sendiri lewat `post-fs-data.sh`:

  ```sh
  /data/adb/modules/nomount/bin/nm module load "$MODDIR"
  ```

  sehingga mount tetap aktif tanpa mengubah setting global NoMount.
- `adb push` ke `/data/adb/modules` ditolak; instalasi manual memakai
  `/data/local/tmp` lalu `su -c cp`.
- USB/adb putus saat layar mati. Setelah reconnect perlu:

  ```sh
  input keyevent KEYCODE_WAKEUP
  wm dismiss-keyguard
  svc power stayon true
  ```

## Ekspektasi kompatibilitas

| Kondisi | Perilaku 6.0 |
|---|---|
| Vendor HyperOS (punya service `campostproc`) | Peluang terbaik: MIA baru bisa jalan |
| Vendor MIUI 14 / lama (selene) | Foto tersimpan, crash setelah simpan; video gagal |
| ROM tanpa `com.android.camera`, arm64, SDK ≥ 29 | Install sebagai priv-app |
| ROM sudah punya Leica Camera | Abort (kecuali `FORCE_INSTALL=1`) |
| `com.android.camera` non-Leica | Diganti (default) / abort |
| Paket sebagai user app di `/data/app` | Dicoba di-uninstall; gagal → abort |
| Modul lain me-mount `com.android.camera` | Abort (kecuali force) |
| Non-arm64 / SDK < 29 | Abort |
| MT6768 tanpa patch MFNR | **Reboot** saat foto |

Kesimpulan: 6.0 di selene adalah **port eksperimental**. Foto bisa diambil
tanpa reboot, tetapi aplikasi tidak stabil dan video tidak jalan. Solusi tuntas
membutuhkan vendor HyperOS (service `campostproc` + engine baru) atau APK 6.0
dari perangkat MTK yang stack native-nya cocok dengan vendor ini.
