# APK payload

`MiuiCamera.apk` tidak disimpan di git (± 125 MB). Isi folder ini dengan salah
satu cara:

1. Ekstrak `apk/MiuiCamera.apk` dari zip rilis di halaman **Releases** (sudah
   terpatch MFNR dan ditandatangani dengan AOSP platform test key), atau
2. Patch APK asli:

   ```sh
   ./tools/fetch-tools.sh
   ./tools/patch-night.sh /path/to/MiuiCamera.apk
   cp /path/to/MiuiCamera-selene.apk module/apk/MiuiCamera.apk
   ```

`./build.sh` memakai APK ini bila tanda tangannya valid. Detail patch dan
analisis ada di `ANALYSIS.md`.
