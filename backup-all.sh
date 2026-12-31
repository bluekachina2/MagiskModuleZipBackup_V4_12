#!/system/bin/sh
# Terminal mode: back up every module (run as root).
case "$0" in */*) MODDIR=${0%/*} ;; *) MODDIR=$(pwd) ;; esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/magisk_module_backup_tool
. "$MODDIR/lib.sh"; mkdir -p "$RUN"; load_settings
ok=0; bad=0
for p in "$MODULES_DIR"/*; do
  [ -d "$p" ] && is_module "$p" || continue
  d=${p##*/}; valid_id "$d" || continue
  if backup_module "$d"; then ok=$((ok+1)); echo "OK   $M_FILE"; else bad=$((bad+1)); echo "FAIL $d: $BK_ERR"; fi
done
echo "Saved to $BACKUP_DIR - $ok ok, $bad failed"
