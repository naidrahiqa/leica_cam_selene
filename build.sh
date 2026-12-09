#!/usr/bin/env bash
# Build the Leica Camera portable module zip.
#
#   ./build.sh [apk] [--force-resign] [--no-hal]
#
# Without arguments it uses "MiuiCamera (1).apk" next to this script.
# The APK is re-signed with the AOSP platform test key so that
# signature-protected permissions can be granted on ROMs built with test keys.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
MODDIR="$ROOT/module"
OUTDIR="$ROOT/out"
BUILD="$OUTDIR/build"
KEYS="$ROOT/keys"
SDK="${ANDROID_HOME:-/home/naidra/Android/Sdk}"
BUILD_TOOLS="${BUILD_TOOLS:-$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)}"
ZIPALIGN="$BUILD_TOOLS/zipalign"
APKSIGNER="$BUILD_TOOLS/apksigner"

APK_SRC=""
FORCE_RESIGN=0
WITH_HAL=1
for arg in "$@"; do
    case "$arg" in
        --force-resign) FORCE_RESIGN=1 ;;
        --no-hal)       WITH_HAL=0 ;;
        -*) echo "unknown option: $arg" >&2; exit 2 ;;
        *)  APK_SRC="$arg" ;;
    esac
done
[ -n "$APK_SRC" ] || APK_SRC="$ROOT/MiuiCamera (1).apk"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing: $1" >&2; exit 1; }; }
need python3
[ -x "$ZIPALIGN" ]  || { echo "missing zipalign in $BUILD_TOOLS" >&2; exit 1; }
[ -x "$APKSIGNER" ] || { echo "missing apksigner in $BUILD_TOOLS" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Signing key: AOSP platform test key (downloaded once, or generated offline)
# ---------------------------------------------------------------------------
mkdir -p "$KEYS"
KEY="$KEYS/platform.pk8"
CERT="$KEYS/platform.x509.pem"

ensure_key() {
    if [ -s "$KEY" ] && [ -s "$CERT" ]; then
        return 0
    fi
    echo "==> fetching AOSP platform test key"
    if curl -fsSL --retry 2 -o "$KEY.tmp" \
            https://raw.githubusercontent.com/aosp-mirror/platform_build/master/target/product/security/platform.pk8 &&
       curl -fsSL --retry 2 -o "$CERT.tmp" \
            https://raw.githubusercontent.com/aosp-mirror/platform_build/master/target/product/security/platform.x509.pem; then
        mv "$KEY.tmp" "$KEY"
        mv "$CERT.tmp" "$CERT"
        return 0
    fi
    echo "! download failed; generating a local signing key instead" >&2
    echo "! (signature-protected permissions will NOT be granted)" >&2
    openssl req -x509 -newkey rsa:2048 -nodes -days 10000 \
        -keyout "$KEYS/local.pem" -out "$CERT" \
        -subj "/C=US/O=LeicaCameraPortable/CN=LeicaCameraPortable" >/dev/null 2>&1
    openssl pkcs8 -topk8 -outform DER -in "$KEYS/local.pem" -nocrypt -out "$KEY"
}

apk_signed_ok() {
    [ -f "$1" ] || return 1
    "$APKSIGNER" verify --print-certs "$1" >/dev/null 2>&1
}

cert_matches() {
    "$APKSIGNER" verify --print-certs "$1" 2>/dev/null \
        | grep -qi "Signer #1 certificate SHA-256 digest: $(cert_sha256)"
}

cert_sha256() {
    openssl x509 -in "$CERT" -noout -fingerprint -sha256 2>/dev/null \
        | sed 's/.*=//;s/://g' | tr 'A-F' 'a-f'
}

# ---------------------------------------------------------------------------
# APK: reuse the checked-in signed copy when possible, otherwise re-sign
# ---------------------------------------------------------------------------
SIGNED_APK="$MODDIR/apk/MiuiCamera.apk"
mkdir -p "$MODDIR/apk"

if [ "$FORCE_RESIGN" = "1" ] || ! apk_signed_ok "$SIGNED_APK"; then
    ensure_key
    [ -f "$APK_SRC" ] || { echo "source APK not found: $APK_SRC" >&2; exit 1; }
    echo "==> re-signing APK with $(basename "$CERT")"
    rm -rf "$BUILD"
    mkdir -p "$BUILD"
    cp -f "$APK_SRC" "$BUILD/input.apk"
    "$ZIPALIGN" -p -f 4 "$BUILD/input.apk" "$BUILD/aligned.apk"
    "$APKSIGNER" sign \
        --key "$KEY" --cert "$CERT" \
        --min-sdk-version 29 \
        --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true \
        --v4-signing-enabled false \
        --out "$SIGNED_APK.tmp" "$BUILD/aligned.apk"
    mv -f "$SIGNED_APK.tmp" "$SIGNED_APK"
    rm -f "$SIGNED_APK.tmp.idsig"
fi

apk_signed_ok "$SIGNED_APK" || { echo "APK signature verification failed" >&2; exit 1; }
if [ -s "$CERT" ] && ! cert_matches "$SIGNED_APK"; then
    echo "! warning: $SIGNED_APK is not signed with $CERT" >&2
    echo "! run: $0 --force-resign" >&2
fi
echo "==> using APK: $SIGNED_APK ($(du -h "$SIGNED_APK" | cut -f1))"

# ---------------------------------------------------------------------------
# Stage module tree
# ---------------------------------------------------------------------------
echo "==> staging module"
rm -rf "$BUILD/module"
mkdir -p "$BUILD/module"
cp -a "$MODDIR/." "$BUILD/module/"
rm -f "$BUILD/module/apk/README.md"
chmod 0755 "$BUILD/module/customize.sh" "$BUILD/module/service.sh" \
           "$BUILD/module/uninstall.sh" \
           "$BUILD/module/META-INF/com/google/android/update-binary"

if [ "$WITH_HAL" = "1" ]; then
    if [ -f "$ROOT/libmtkcam_hwnode.so" ]; then
        cp -f "$ROOT/libmtkcam_hwnode.so" "$BUILD/module/hal/libmtkcam_hwnode.so"
    elif [ -f "$MODDIR/hal/libmtkcam_hwnode.so" ]; then
        echo "==> using HAL payload already in module/hal"
    else
        echo "libmtkcam_hwnode.so missing (root or module/hal)" >&2
        exit 1
    fi
else
    rm -rf "$BUILD/module/hal"
fi

# ---------------------------------------------------------------------------
# Build the zip
# ---------------------------------------------------------------------------
VERSION=$(sed -n 's/^version=//p' "$MODDIR/module.prop" | head -1)
OUTZIP="$OUTDIR/leica_camera_portable-${VERSION}.zip"
echo "==> packing $OUTZIP"
python3 "$ROOT/make_zip.py" "$BUILD/module" "$OUTZIP"

echo
echo "==> sanity check"
python3 - "$OUTZIP" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = z.namelist()
required = [
    "module.prop", "customize.sh", "service.sh", "uninstall.sh",
    "META-INF/com/google/android/update-binary",
    "META-INF/com/google/android/updater-script",
    "permissions/privapp-permissions-com.android.camera.xml",
]
missing = [n for n in required if n not in names]
apk = [n for n in names if n.endswith("MiuiCamera.apk")]
print(f"files: {len(names)}, APK: {apk or 'MISSING'}")
if missing:
    print("missing:", *missing, sep="\n  ")
    raise SystemExit(1)
print("ok")
PY
sha256sum "$OUTZIP" | tee "$OUTZIP.sha256"
