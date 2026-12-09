#!/system/bin/sh
# Runs when the module is removed by Magisk / KernelSU / APatch.
# Restores the global settings that service.sh changed and removes app data.

LOG_DIR=/data/adb/leica_camera
STATE=$LOG_DIR/state.conf

log() {
    mkdir -p "$LOG_DIR" 2>/dev/null
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] uninstall: $*" >>"$LOG_DIR/uninstall.log" 2>/dev/null
}

KEEP_USER_DATA=0
HIDDEN_API_POLICY=1
[ -f "$STATE" ] && . "$STATE" 2>/dev/null

log "start (root manager: ${ROOT_MANAGER:-unknown})"

# Undo the global hidden-API switch installed by service.sh.
if [ "$HIDDEN_API_POLICY" = "1" ]; then
    settings delete global hidden_api_policy >/dev/null 2>&1
    log "hidden_api_policy reset"
fi

# Remove app data unless the user asked to keep it.
if [ "$KEEP_USER_DATA" != "1" ]; then
    if command -v pm >/dev/null 2>&1; then
        pm clear com.android.camera >/dev/null 2>&1 && log "app data cleared"
    fi
fi

# Remove the temporary working directory but keep logs/backups for reference.
log "done"
exit 0
