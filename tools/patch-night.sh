#!/usr/bin/env bash
#
# patch-night.sh — patch XiaomiCamera (Leica Camera) untuk selene / MT6768.
#
#   MT6768 tidak punya blok MFB sama sekali. Aplikasi tetap meminta hardware
#   MFNR => HAL menunggu MFB yang tidak pernah selesai => CMDQ timeout =>
#   kernel panic (reboot) saat foto diambil.
#
#   Patch memaksa nilai di TITIK PENULISAN TAG (MiCameraCompatBaseImpl),
#   jadi berlaku untuk semua mode sekaligus:
#       applyMfnr           -> false   hardware MFB  MATI
#       applySwMfnr         -> true    software MFNR NYALA
#       applySuperNightMfnr -> false   super-night MFB MATI
#
# PEMAKAIAN
#   ./tools/patch-night.sh <MiuiCamera.apk> [-o OUTPUT] [--work DIR] [--keep]
#
#     -o OUTPUT   nama APK hasil (default: <input>-selene.apk)
#     --work DIR  direktori kerja (default: ./build)
#     --keep      jangan hapus direktori kerja
#
# Exit 0 = APK ter-patch & ter-sign. Exit 1 = gagal (APK output tidak ditulis).
#
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APKTOOL="$SCRIPT_DIR/apktool.jar"
PATCHER="$SCRIPT_DIR/patch_night.py"
KEYS="$ROOT_DIR/keys"
SDK="${ANDROID_HOME:-/home/naidra/Android/Sdk}"
BUILD_TOOLS="${BUILD_TOOLS:-$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)}"

die()  { printf '\n  [X] FATAL: %s\n\n' "$*" >&2; exit 1; }
step() { printf '\n\033[1m[%s/5] %s\033[0m\n' "$1" "$2"; }
info() { printf '  %s\n' "$*"; }

INPUT=""; OUTPUT=""; WORK=""; KEEP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output) OUTPUT="$2"; shift 2 ;;
    --work)      WORK="$2"; shift 2 ;;
    --keep)      KEEP=1; shift ;;
    -h|--help)
        sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
        exit 0 ;;
    -*)          echo "[X] unknown option: $1" >&2; exit 2 ;;
    *)           [[ -z "$INPUT" ]] && INPUT="$1" || { echo "[X] too many arguments: $1" >&2; exit 2; }
                 shift ;;
  esac
done

[[ -n "$INPUT" ]] || { sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; die "no input APK given"; }
[[ -f "$INPUT" ]] || die "input APK not found: $INPUT"
[[ -f "$APKTOOL" ]] || die "apktool.jar not found — run ./tools/fetch-tools.sh first"
[[ -f "$PATCHER" ]] || die "patch_night.py not found next to this script"
[[ -x "$BUILD_TOOLS/zipalign" ]]  || die "zipalign not found in $BUILD_TOOLS"
[[ -x "$BUILD_TOOLS/apksigner" ]] || die "apksigner not found in $BUILD_TOOLS"
command -v java >/dev/null 2>&1 || die "java not found in PATH"

INPUT="$(readlink -f "$INPUT")"
[[ -n "$OUTPUT" ]] || OUTPUT="${INPUT%.apk}-selene.apk"
[[ -n "$WORK" ]]   || WORK="$ROOT_DIR/build"
mkdir -p "$WORK"
WORK="$(readlink -f "$WORK")"
DEC="$WORK/decoded"

echo
echo "=========================================================="
echo " patch-night : Leica Camera port untuk selene / MT6768"
echo "=========================================================="
info "input  : $INPUT"
info "output : $OUTPUT"
info "work   : $WORK"

step 1 "Decode APK -> smali"
if [[ ! -d "$DEC" ]]; then
  java -Xmx8g -jar "$APKTOOL" d -r -f -o "$DEC" "$INPUT" 2>&1 | sed 's/^/    /'
else
  info "(pakai decode cache di $DEC)"
fi
[[ -d "$DEC" ]] || die "decode failed, $DEC was not created"
info "smali files : $(find "$DEC" -name '*.smali' | wc -l)"

step 2 "Patch MiCameraCompatBaseImpl"
python3 "$PATCHER" "$DEC" || die "patching failed — APK tidak dibangun"

step 3 "Rebuild APK"
UNSIGNED="$WORK/unsigned.apk"
rm -f "$UNSIGNED"
java -Xmx8g -jar "$APKTOOL" b "$DEC" -o "$UNSIGNED" 2>&1 | sed 's/^/    /'
[[ -f "$UNSIGNED" ]] || die "build failed, $UNSIGNED was not created"
info "unsigned : $(stat -c%s "$UNSIGNED") byte"

step 4 "Zipalign + sign (AOSP platform key)"
KEY="$KEYS/platform.pk8"; CERT="$KEYS/platform.x509.pem"
if [[ ! -s "$KEY" || ! -s "$CERT" ]]; then
  mkdir -p "$KEYS"
  curl -fsSL --retry 2 -o "$KEY" \
    https://raw.githubusercontent.com/aosp-mirror/platform_build/master/target/product/security/platform.pk8 \
    || die "gagal mengunduh platform.pk8"
  curl -fsSL --retry 2 -o "$CERT" \
    https://raw.githubusercontent.com/aosp-mirror/platform_build/master/target/product/security/platform.x509.pem \
    || die "gagal mengunduh platform.x509.pem"
fi
ALIGNED="$WORK/aligned.apk"
"$BUILD_TOOLS/zipalign" -p -f 4 "$UNSIGNED" "$ALIGNED"
[[ -n "$OUTPUT" ]] || die "output path kosong"
"$BUILD_TOOLS/apksigner" sign \
  --key "$KEY" --cert "$CERT" \
  --min-sdk-version 29 \
  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true \
  --v4-signing-enabled false \
  --out "$OUTPUT" "$ALIGNED" 2>&1 | grep -v '^WARNING' | sed 's/^/    /' || true
"$BUILD_TOOLS/apksigner" verify "$OUTPUT" || die "signature verification failed"
info "signed   : $(stat -c%s "$OUTPUT") byte"

step 5 "Verify patch (baca ulang APK hasil)"
VDIR="$WORK/verify"
rm -rf "$VDIR"
java -Xmx8g -jar "$APKTOOL" d -r -f -o "$VDIR" "$OUTPUT" >"$WORK/verify-decode.log" 2>&1 \
  || { tail -20 "$WORK/verify-decode.log" | sed 's/^/    /'; die "hasil APK tidak bisa di-decode"; }
python3 "$PATCHER" "$VDIR" --check || die "VERIFIKASI GAGAL — patch tidak lengkap"
rm -rf "$VDIR"

unzip -t "$OUTPUT" >/dev/null 2>&1 || die "hasil APK korup (zip CRC gagal)"
info "zip CRC  : OK"
info "sha256   : $(sha256sum "$OUTPUT" | cut -d' ' -f1)"

[[ "$KEEP" -eq 1 ]] || { rm -rf "$DEC" "$WORK/aligned.apk" "$WORK/unsigned.apk"; }

cat <<EOF

==========================================================
 DONE
==========================================================
  output : $OUTPUT
  sha256 : $(sha256sum "$OUTPUT" | cut -d' ' -f1)

  langkah berikutnya:
    cp "$OUTPUT" module/apk/MiuiCamera.apk
    ./build.sh            # membungkus zip modul
EOF
