#!/system/bin/sh
# KernelSU / APatch module hook, runs before PackageManager scans /system.
#
# NoMount (a metamodule) replaces KernelSU/APatch native mounts with VFS path
# redirection. When NoMount is in safe mode it skips every module, so a module
# that only ships /system files would install successfully but never appear.
# Load just this module through NoMount's own loader; if NoMount is enabled it
# already injects us and this is a harmless no-op.

MODDIR=${0%/*}
NM=/data/adb/modules/nomount/bin/nm

[ -x "$NM" ] || exit 0
[ -d "$MODDIR/system" ] || exit 0

"$NM" module load "$MODDIR" >/dev/null 2>&1
exit 0
