#!/usr/bin/env bash
#
# fetch-tools.sh — unduh apktool yang dibutuhkan patch-night.sh
#
#   ./tools/fetch-tools.sh
#
# apktool.jar (~24 MB) sengaja tidak disimpan di repo.
#
set -Eeuo pipefail

cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APKTOOL_VER="2.11.1"

info() { printf '  %s\n' "$*"; }
die()  { printf '\n  [X] %s\n\n' "$*" >&2; exit 1; }

command -v java >/dev/null 2>&1 || die "java not found. Install JDK 17+ and retry."
command -v curl >/dev/null 2>&1 || die "curl not found."

if [[ ! -s apktool.jar ]]; then
    info "downloading apktool ${APKTOOL_VER}…"
    curl -sSL -o apktool.jar \
        "https://github.com/iBotPeaches/Apktool/releases/download/v${APKTOOL_VER}/apktool_${APKTOOL_VER}.jar"
    [[ -s apktool.jar ]] || die "failed to download apktool"
fi
info "apktool.jar  $(du -h apktool.jar | cut -f1)"

printf '\n  [OK] tooling ready.\n  Next:  ./tools/patch-night.sh <MiuiCamera.apk>\n\n'
