#!/system/bin/sh
# Leica Camera (MiuiCamera) portable module installer
# Compatible with Magisk, KernelSU and APatch (Magisk module format).
#
# Executed by the root manager after the zip has been extracted to $MODPATH.
# Must stay POSIX sh / busybox compatible.

umask 022

MODID=leica_camera_portable
APK_NAME=MiuiCamera.apk
CAMERA_PKG=com.android.camera
LOG_DIR=/data/adb/leica_camera
LOG_FILE=$LOG_DIR/install.log

# ---------------------------------------------------------------------------
# Compatibility helpers (Magisk defines these; KernelSU/APatch may not)
# ---------------------------------------------------------------------------
if ! command -v ui_print >/dev/null 2>&1; then
    ui_print() { echo "$1"; }
fi
if ! command -v abort >/dev/null 2>&1; then
    abort() { ui_print "! $1"; exit 1; }
fi
# Do not rely on the root manager's set_perm: KernelSU/APatch do not all use
# the Magisk argument order, which silently produced "chown: 0" errors. Use a
# private helper with a single fixed signature instead.
lc_set_perm() {
    # lc_set_perm <mode> <path>
    chown 0:0 "$2" 2>/dev/null || chown 0 0 "$2" 2>/dev/null
    chmod "$1" "$2" 2>/dev/null
}

log() {
    mkdir -p "$LOG_DIR" 2>/dev/null
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >>"$LOG_FILE" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
[ -n "$MODPATH" ] || MODPATH=$(pwd)
[ -d "$MODPATH" ] || abort "MODPATH is not a directory: $MODPATH"

mkdir -p "$LOG_DIR" 2>/dev/null
: >"$LOG_FILE" 2>/dev/null

# ---------------------------------------------------------------------------
# User config (optional)
#   Edit config.prop in the zip, or place /sdcard/leica-camera.conf
# ---------------------------------------------------------------------------
FORCE_INSTALL=0          # 1 = install even if a Leica camera is already present
REPLACE_EXISTING=1       # 1 = replace a non-Leica com.android.camera package
INSTALL_HAL=0            # 1 = also mount libmtkcam_hwnode.so (MTK, device-specific!)
GRANT_PERMISSIONS=1      # 1 = grant runtime permissions + appops after boot
HIDDEN_API_POLICY=1      # 1 = allow hidden-API reflection (needed by MIUI code)
KEEP_USER_DATA=0         # 1 = keep app data on uninstall

if [ -f /sdcard/leica-camera.conf ]; then
    . /sdcard/leica-camera.conf
fi
if [ -f "$MODPATH/config.prop" ]; then
    . "$MODPATH/config.prop"
fi

# ---------------------------------------------------------------------------
# Root manager / mount backend detection
# ---------------------------------------------------------------------------
ROOT_MANAGER="Unknown"
# KernelSU and APatch export MAGISK_VER for Magisk-module compatibility, so the
# manager-specific markers must win over MAGISK_VER.
if [ -n "$KSU" ] || [ -d /data/adb/ksu ]; then
    ROOT_MANAGER="KernelSU"
elif [ -n "$APATCH" ] || [ -d /data/adb/ap ]; then
    ROOT_MANAGER="APatch"
elif [ -n "$MAGISK_VER" ] || [ -d /data/adb/magisk ]; then
    ROOT_MANAGER="Magisk"
fi

ROOT_VERSION=""
case "$ROOT_MANAGER" in
    Magisk)   ROOT_VERSION="$MAGISK_VER" ;;
    KernelSU) ROOT_VERSION="${KSU_VER:-}"
              [ -z "$ROOT_VERSION" ] && ROOT_VERSION=$(ksud -V 2>/dev/null | head -1) ;;
    APatch)   ROOT_VERSION="${APATCH_VER:-${APATCH_VER_CODE:-}}" ;;
esac

MOUNT_BACKEND="magic-mount"
MOUNT_NOTES=""
NOMOUNT_DISABLED=0
if grep -qE ' /(system|system_ext|product|vendor|odm) overlay ' /proc/mounts 2>/dev/null; then
    MOUNT_BACKEND="overlayfs"
fi
if [ -d /data/adb/modules/mountify ] || [ -d /data/adb/mountify ]; then
    MOUNT_NOTES="$MOUNT_NOTES mountify"
fi
if [ -d /data/adb/modules/meta-overlayfs ] || [ -d /data/adb/modules/magisk-overlayfs ]; then
    MOUNT_NOTES="$MOUNT_NOTES overlayfs-metamodule"
fi
if [ -d /data/adb/modules/nomount ] || [ -d /data/adb/nomount ]; then
    MOUNT_NOTES="$MOUNT_NOTES nomount-metamodule"
    # NoMount has its own "safe mode" flag. While it exists, no module system
    # files are injected, so a successful install would look unmounted after
    # reboot.
    [ -f /data/adb/nomount/disable ] && NOMOUNT_DISABLED=1
fi
[ -n "$MOUNT_NOTES" ] && MOUNT_BACKEND="$MOUNT_BACKEND+$MOUNT_NOTES"

# Scan installed modules for mount helpers, camera and HAL conflicts.
EXISTING_CAM_MODULES=""
EXISTING_HAL_MODULES=""
MOUNT_MODULES=""
CONFLICT_TMP="$LOG_DIR/conflict_modules.tmp"
rm -f "$CONFLICT_TMP"

for mdir in /data/adb/modules/* /data/adb/modules_update/*; do
    [ -d "$mdir" ] || continue
    [ -f "$mdir/module.prop" ] || continue
    mid=$(sed -n 's/^id=//p' "$mdir/module.prop" 2>/dev/null | head -1 | tr -d '\r')
    [ -n "$mid" ] || mid=$(basename "$mdir")

    # Never treat this module (or its staged update) as a conflicting module.
    [ "$mid" = "$MODID" ] && continue

    case "$mid" in
        *mountify*|*overlayfs*|*hybrid-mount*|*magic-mount*|*susfs*|*meta-hybrid*|*nomount*)
            MOUNT_MODULES="$MOUNT_MODULES $mid"
            ;;
    esac

    if [ -d "$mdir/system" ]; then
        find "$mdir/system" -type f -name '*.apk' 2>/dev/null | while IFS= read -r apk; do
            if command -v unzip >/dev/null 2>&1; then
                unzip -p "$apk" AndroidManifest.xml 2>/dev/null | tr -d '\000' \
                    | grep -aq 'com.android.camera' && echo "$mid:$apk" >>"$CONFLICT_TMP"
            elif grep -aq 'com.android.camera' "$apk" 2>/dev/null; then
                echo "$mid:$apk" >>"$CONFLICT_TMP"
            fi
        done
        if [ -f "$mdir/system/vendor/lib64/libmtkcam_hwnode.so" ] || \
           [ -f "$mdir/system/vendor/lib/libmtkcam_hwnode.so" ]; then
            EXISTING_HAL_MODULES="$EXISTING_HAL_MODULES $mid"
        fi
    fi
done
[ -f "$CONFLICT_TMP" ] && {
    EXISTING_CAM_MODULES=$(sort -u "$CONFLICT_TMP" | tr '\n' ' ')
    rm -f "$CONFLICT_TMP"
}

# ---------------------------------------------------------------------------
# Basic device checks
# ---------------------------------------------------------------------------
SDK=$(getprop ro.build.version.sdk 2>/dev/null)
[ -n "$SDK" ] || SDK=0
ABI=$(getprop ro.product.cpu.abi 2>/dev/null)
ABILIST=$(getprop ro.product.cpu.abilist 2>/dev/null)
HW=$(getprop ro.hardware 2>/dev/null)
PLATFORM=$(getprop ro.board.platform 2>/dev/null)
DEVICE=$(getprop ro.product.device 2>/dev/null)
MODEL=$(getprop ro.product.model 2>/dev/null)

ui_print "***************************************************"
ui_print " Leica Camera (MiuiCamera) portable installer"
ui_print " Device: ${MODEL:-unknown} (${DEVICE:-unknown})"
ui_print " Root:   ${ROOT_MANAGER}${ROOT_VERSION:+ $ROOT_VERSION}"
ui_print " Mount:  ${MOUNT_BACKEND}"
ui_print "***************************************************"

log "root=$ROOT_MANAGER version=$ROOT_VERSION mount=$MOUNT_BACKEND"
log "device=$DEVICE model=$MODEL sdk=$SDK abi=$ABI abilist=$ABILIST hw=$HW platform=$PLATFORM"
log "existing_camera_modules=${EXISTING_CAM_MODULES:-none}"
log "existing_hal_modules=${EXISTING_HAL_MODULES:-none}"
log "nomount_disabled=$NOMOUNT_DISABLED"

if [ "$NOMOUNT_DISABLED" = "1" ]; then
    ui_print "- NoMount metamodule detected but its safe mode is ON."
    ui_print "  System files will NOT be mounted after reboot until you"
    ui_print "  enable NoMount (delete /data/adb/nomount/disable or use its WebUI)."
fi

[ "$SDK" -ge 29 ] 2>/dev/null || abort "Android 10 (SDK 29) or newer is required. Detected SDK: $SDK"
case " $ABI $ABILIST " in
    *" arm64-v8a "*) : ;;
    *) abort "This APK contains arm64-v8a native libraries only. Device ABI: ${ABI:-unknown}" ;;
esac

if [ -n "$EXISTING_CAM_MODULES" ]; then
    ui_print "- Camera package also provided by: $EXISTING_CAM_MODULES"
fi
if [ -n "$EXISTING_HAL_MODULES" ]; then
    ui_print "- libmtkcam_hwnode.so already mounted by: $EXISTING_HAL_MODULES"
fi
if [ -n "$MOUNT_MODULES" ]; then
    ui_print "- Mount helper modules:$MOUNT_MODULES"
fi

# ---------------------------------------------------------------------------
# APK inspection helpers
# ---------------------------------------------------------------------------
apk_is_leica() {
    # resources.arsc is normally stored (not deflated) and contains the Leica
    # branding strings. Fall back to decompressing it if needed.
    if grep -aqi 'leica' "$1" 2>/dev/null; then
        return 0
    fi
    if command -v unzip >/dev/null 2>&1; then
        unzip -p "$1" resources.arsc 2>/dev/null | grep -aqi 'leica'
        return $?
    fi
    return 1
}

# Resolve the installed path of the exact package name. PackageManager is the
# only trustworthy source here: grepping APK contents also matches apps that
# merely *reference* com.android.camera (e.g. CameraExtensionsProxy), which is
# not the camera package itself and must not be replaced.
find_existing_camera() {
    _p=""
    if command -v cmd >/dev/null 2>&1; then
        _line=$(cmd package list packages -f "$CAMERA_PKG" 2>/dev/null | tr -d '\r' \
                | awk -F= -v pkg="$CAMERA_PKG" '$NF == pkg { print; exit }')
        case "$_line" in
            package:*)
                _p=${_line#package:}
                _p=${_p%=*}
                ;;
        esac
    fi
    if [ -z "$_p" ] && command -v pm >/dev/null 2>&1; then
        _p=$(pm path "$CAMERA_PKG" 2>/dev/null | sed -n 's/^package://p' | head -1 | tr -d '\r')
    fi
    echo "$_p"
}

# Map a real partition path (e.g. /product/priv-app/X) to the path inside the
# module tree (system/product/priv-app/X).
module_path_for() {
    case "$1" in
        /system/*)     echo "system/${1#/system/}" ;;
        /system_ext/*) echo "system/system_ext/${1#/system_ext/}" ;;
        /product/*)    echo "system/product/${1#/product/}" ;;
        /vendor/*)     echo "system/vendor/${1#/vendor/}" ;;
        /odm/*)        echo "system/odm/${1#/odm/}" ;;
        /my_product/*) echo "system/my_product/${1#/my_product/}" ;;
        *)             echo "" ;;
    esac
}

EXISTING_CAMERA=$(find_existing_camera)

# A package in /data/app (user app, or an update on top of a system app) wins
# over any system copy and has a different signing key, so it must go first.
if [ -n "$EXISTING_CAMERA" ]; then
    case "$EXISTING_CAMERA" in
        /data/*)
            if [ "$REPLACE_EXISTING" = "1" ] || [ "$FORCE_INSTALL" = "1" ]; then
                ui_print "- User/updated copy of $CAMERA_PKG found"
                ui_print "  Removing it so the system copy can take effect..."
                pm uninstall -k "$CAMERA_PKG" >/dev/null 2>&1
                sleep 2
                EXISTING_CAMERA=$(find_existing_camera)
                case "$EXISTING_CAMERA" in
                    /data/*) pm uninstall -k --user 0 "$CAMERA_PKG" >/dev/null 2>&1; sleep 2
                             EXISTING_CAMERA=$(find_existing_camera) ;;
                esac
                log "after uninstall: ${EXISTING_CAMERA:-none}"
            fi
            ;;
    esac
fi

TARGET_REL=""
TARGET_REASON=""
OUR_MODULE_INSTALLED=0
[ -f "/data/adb/modules/$MODID/module.prop" ] && OUR_MODULE_INSTALLED=1

# ---------------------------------------------------------------------------
# Decide whether to install, and where
# ---------------------------------------------------------------------------
if [ -n "$EXISTING_CAMERA" ]; then
    if apk_is_leica "$EXISTING_CAMERA"; then
        if [ "$FORCE_INSTALL" = "1" ] || [ "$OUR_MODULE_INSTALLED" = "1" ]; then
            ui_print "- Existing Leica camera (upgrade/force): $EXISTING_CAMERA"
        else
            abort "This ROM already ships a Leica/MiuiCamera build:
  $EXISTING_CAMERA

Nothing to do. This module targets ROMs that do NOT include a Leica
camera by default. To overwrite it anyway, set FORCE_INSTALL=1 in
config.prop (or /sdcard/leica-camera.conf) and reinstall."
        fi
    else
        ui_print "- Existing $CAMERA_PKG found (non-Leica): $EXISTING_CAMERA"
        if [ "$REPLACE_EXISTING" != "1" ]; then
            abort "$CAMERA_PKG already exists at:
  $EXISTING_CAMERA
Set REPLACE_EXISTING=1 in config.prop to replace it."
        fi
    fi

    case "$EXISTING_CAMERA" in
        /data/*)
            abort "$CAMERA_PKG is still installed as a user app at:
  $EXISTING_CAMERA
Uninstall it manually (Settings > Apps > Camera > Uninstall, or
\"pm uninstall $CAMERA_PKG\" as root), then install this module again."
            ;;
        *)
            PART_DIR=$(dirname "$EXISTING_CAMERA")       # e.g. /system/priv-app/MiuiCamera
            case "$PART_DIR" in
                */priv-app/*)
                    # Replace the whole directory, keeping the original APK name.
                    TARGET_REL=$(module_path_for "$PART_DIR")/$(basename "$EXISTING_CAMERA")
                    TARGET_REASON="replacing $EXISTING_CAMERA (in place)"
                    TARGET_PARENT="$PART_DIR"
                    ;;
                *)
                    # Non-priv app directory: install as a privileged app and hide
                    # the old copy with a .replace marker.
                    TARGET_REL="system/priv-app/MiuiCamera/$APK_NAME"
                    TARGET_REASON="replacing $EXISTING_CAMERA (moved to priv-app)"
                    TARGET_PARENT="$PART_DIR"
                    ;;
            esac
            ;;
    esac
else
    TARGET_REL="system/priv-app/MiuiCamera/$APK_NAME"
    TARGET_REASON="fresh install (no existing $CAMERA_PKG)"
fi

if [ -n "$EXISTING_CAM_MODULES" ] && [ "$FORCE_INSTALL" != "1" ]; then
    abort "Another root module already provides $CAMERA_PKG:
  $EXISTING_CAM_MODULES
Remove/disable that module first, or set FORCE_INSTALL=1."
fi

ui_print "- Target: /${TARGET_REL#system/} ($TARGET_REASON)"

# ---------------------------------------------------------------------------
# APK + allowlist
# ---------------------------------------------------------------------------
SRC_APK="$MODPATH/apk/$APK_NAME"
[ -f "$SRC_APK" ] || SRC_APK="$MODPATH/$APK_NAME"
[ -f "$SRC_APK" ] || abort "APK payload not found in module zip (apk/$APK_NAME)"

DEST="$MODPATH/$TARGET_REL"
DEST_DIR=$(dirname "$DEST")
mkdir -p "$DEST_DIR" || abort "Cannot create $DEST_DIR"

# If we replace an existing ROM directory, mark it for full replacement so the
# stock APK inside it disappears instead of colliding with ours.
if [ -n "$TARGET_PARENT" ]; then
    MARK_DIR="$MODPATH/$(module_path_for "$TARGET_PARENT")"
    mkdir -p "$MARK_DIR"
    : >"$MARK_DIR/.replace"
    lc_set_perm 0644 "$MARK_DIR/.replace"
fi

mv -f "$SRC_APK" "$DEST" || abort "Cannot move APK to $DEST"
rmdir "$MODPATH/apk" 2>/dev/null

lc_set_perm 0644 "$DEST"
lc_set_perm 0755 "$DEST_DIR"

# Native libraries the APK loads from <codePath>/lib/<abi> rather than from
# inside the APK. The Java side calls System.loadLibrary("camera_algoup_jni.xiaomi")
# and "camera_mianode_jni.xiaomi", so these must sit next to the APK:
#   libcamera_algoup_jni.xiaomi.so  (lineage-23.2 / Android 16 build)
#   libcamera_mianode_jni.xiaomi.so (lineage-23.2 / Android 16 build)
#   libgui_shim_miuicamera.so       (fills BnProducerListener::onBufferDetached)
# The remaining libs are legacy 5.0 payloads kept for ABI completeness.
# Without them the camera dies with UnsatisfiedLinkError during init.
if [ -d "$MODPATH/lib" ]; then
    for abidir in "$MODPATH"/lib/*; do
        [ -d "$abidir" ] || continue
        abi=$(basename "$abidir")
        libdir="$DEST_DIR/lib/$abi"
        mkdir -p "$libdir" || continue
        for so in "$abidir"/*.so; do
            [ -f "$so" ] || continue
            mv -f "$so" "$libdir/" && lc_set_perm 0644 "$libdir/$(basename "$so")"
        done
        lc_set_perm 0755 "$libdir"
        rmdir "$abidir" 2>/dev/null
    done
    rmdir "$MODPATH/lib" 2>/dev/null
fi

PERM_DIR="$MODPATH/system/etc/permissions"
mkdir -p "$PERM_DIR"
if [ -f "$MODPATH/permissions/privapp-permissions-com.android.camera.xml" ]; then
    mv -f "$MODPATH/permissions/privapp-permissions-com.android.camera.xml" \
          "$PERM_DIR/privapp-permissions-com.android.camera.xml"
    rmdir "$MODPATH/permissions" 2>/dev/null
    lc_set_perm 0644 "$PERM_DIR/privapp-permissions-com.android.camera.xml"
    lc_set_perm 0755 "$PERM_DIR"
else
    ui_print "! Warning: privapp permission allowlist missing"
fi

# ---------------------------------------------------------------------------
# Optional MTK camera HAL override
# ---------------------------------------------------------------------------
is_mtk() {
    case "$HW $PLATFORM" in
        *mt[0-9]*|*MT[0-9]*|*mediatek*|*MTK*) return 0 ;;
    esac
    return 1
}

HAL_SRC="$MODPATH/hal/libmtkcam_hwnode.so"
HAL_REL="system/vendor/lib64/libmtkcam_hwnode.so"
HAL_INSTALLED=0
HAL_BACKUP=""

if [ "$INSTALL_HAL" = "1" ] || [ "$INSTALL_HAL" = "true" ]; then
    [ -f "$HAL_SRC" ] || abort "INSTALL_HAL=1 but hal/libmtkcam_hwnode.so is missing"
    if ! is_mtk; then
        ui_print "! Warning: device does not look like MediaTek (hw=$HW platform=$PLATFORM)"
        ui_print "! Continuing because INSTALL_HAL=1 was set explicitly."
    fi
    if [ -f /vendor/lib64/libmtkcam_hwnode.so ]; then
        mkdir -p "$LOG_DIR/backup"
        cp -af /vendor/lib64/libmtkcam_hwnode.so "$LOG_DIR/backup/libmtkcam_hwnode.so.stock" 2>/dev/null \
            && HAL_BACKUP="$LOG_DIR/backup/libmtkcam_hwnode.so.stock"
    fi
    mkdir -p "$MODPATH/system/vendor/lib64"
    mv -f "$HAL_SRC" "$MODPATH/$HAL_REL"
    rmdir "$MODPATH/hal" 2>/dev/null
    lc_set_perm 0644 "$MODPATH/$HAL_REL"
    lc_set_perm 0755 "$MODPATH/system/vendor/lib64"
    command -v chcon >/dev/null 2>&1 && \
        chcon u:object_r:vendor_file:s0 "$MODPATH/$HAL_REL" 2>/dev/null
    HAL_INSTALLED=1
    ui_print "- MTK HAL override: installed (libmtkcam_hwnode.so)"
    if [ -n "$EXISTING_HAL_MODULES" ]; then
        ui_print "! Warning: another module also mounts libmtkcam_hwnode.so:$EXISTING_HAL_MODULES"
    fi
else
    rm -rf "$MODPATH/hal"
    ui_print "- MTK HAL override: not installed (stock vendor HAL will be used)"
fi

# ---------------------------------------------------------------------------
# SELinux contexts / final permissions
# ---------------------------------------------------------------------------
if command -v chcon >/dev/null 2>&1; then
    chcon -R u:object_r:system_file:s0 "$MODPATH/system/priv-app" 2>/dev/null
    chcon -R u:object_r:system_file:s0 "$MODPATH/system/app" 2>/dev/null
    chcon -R u:object_r:system_file:s0 "$MODPATH/system/system_ext" 2>/dev/null
    chcon -R u:object_r:system_file:s0 "$MODPATH/system/etc/permissions" 2>/dev/null
    chcon -R u:object_r:vendor_file:s0 "$MODPATH/system/vendor/lib64" 2>/dev/null
fi

# Persist effective settings for service.sh / uninstall.sh.
{
    echo "ROOT_MANAGER=$ROOT_MANAGER"
    echo "TARGET_REL=$TARGET_REL"
    echo "HAL_INSTALLED=$HAL_INSTALLED"
    echo "HAL_BACKUP=$HAL_BACKUP"
    echo "GRANT_PERMISSIONS=$GRANT_PERMISSIONS"
    echo "HIDDEN_API_POLICY=$HIDDEN_API_POLICY"
    echo "KEEP_USER_DATA=$KEEP_USER_DATA"
    echo "FORCE_INSTALL=$FORCE_INSTALL"
    echo "EXISTING_CAMERA=$EXISTING_CAMERA"
} >"$LOG_DIR/state.conf" 2>/dev/null

log "installed apk -> $DEST"
log "hal_installed=$HAL_INSTALLED backup=$HAL_BACKUP"
ui_print "- Installation complete. Reboot required."
ui_print "- Config/log: /data/adb/leica_camera/"
