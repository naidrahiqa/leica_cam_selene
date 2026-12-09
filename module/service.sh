#!/system/bin/sh
# Late-start service: wait for the package manager, grant runtime permissions,
# apply the hidden-API policy needed by the MIUI camera framework, and
# whitelist the app from Doze.
# Runs as root under Magisk / KernelSU / APatch.

MODDIR=${0%/*}
LOG_DIR=/data/adb/leica_camera
LOG_FILE=$LOG_DIR/service.log
STATE=$LOG_DIR/state.conf
PKG=com.android.camera

log() {
    mkdir -p "$LOG_DIR" 2>/dev/null
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >>"$LOG_FILE" 2>/dev/null
}

# Wait for the framework to be ready (max ~10 minutes).
i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
    i=$((i + 1))
    if [ "$i" -gt 300 ]; then
        log "boot_completed timeout"
        exit 0
    fi
    sleep 2
done

GRANT_PERMISSIONS=1
HIDDEN_API_POLICY=1
[ -f "$STATE" ] && . "$STATE" 2>/dev/null

if [ -f "$MODDIR/disable" ]; then
    log "module disabled, skipping"
    exit 0
fi

# Wait until PackageManager knows the package (module APK is mounted early,
# but the scan can take a while on a busy boot).
i=0
while [ "$i" -lt 60 ]; do
    if pm path "$PKG" >/dev/null 2>&1; then
        break
    fi
    i=$((i + 1))
    sleep 2
done
if ! pm path "$PKG" >/dev/null 2>&1; then
    log "$PKG not found by PackageManager after wait; giving up"
    exit 0
fi

log "service start (root manager: ${ROOT_MANAGER:-unknown})"

if [ "$GRANT_PERMISSIONS" = "1" ]; then
    for p in \
        android.permission.CAMERA \
        android.permission.RECORD_AUDIO \
        android.permission.ACCESS_FINE_LOCATION \
        android.permission.ACCESS_COARSE_LOCATION \
        android.permission.READ_MEDIA_IMAGES \
        android.permission.READ_MEDIA_VIDEO \
        android.permission.READ_MEDIA_AUDIO \
        android.permission.READ_EXTERNAL_STORAGE \
        android.permission.WRITE_EXTERNAL_STORAGE \
        android.permission.POST_NOTIFICATIONS \
        android.permission.VIBRATE
    do
        pm grant "$PKG" "$p" >/dev/null 2>&1 && log "granted $p"
    done

    # App-ops that pm grant cannot handle.
    appops set "$PKG" MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1
    appops set "$PKG" SYSTEM_ALERT_WINDOW allow >/dev/null 2>&1
    appops set "$PKG" CAMERA allow >/dev/null 2>&1
    appops set "$PKG" RECORD_AUDIO allow >/dev/null 2>&1
    dumpsys deviceidle whitelist +"$PKG" >/dev/null 2>&1
fi

# MIUI camera reflects into ActivityThread/ContextImpl private fields. On a
# non-MIUI ROM the default hidden-API policy makes that reflection fail and the
# application can crash before the camera UI appears.
if [ "$HIDDEN_API_POLICY" = "1" ]; then
    if settings put global hidden_api_policy 1 >/dev/null 2>&1; then
        log "hidden_api_policy=1"
    else
        log "failed to set hidden_api_policy"
    fi
    # Force a fresh process so the new policy is picked up.
    am force-stop "$PKG" >/dev/null 2>&1
fi

log "service done"
exit 0
