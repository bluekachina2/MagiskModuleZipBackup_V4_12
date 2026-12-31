SKIPUNZIP=0
ui_print "*******************************"
ui_print " Magisk Module Backup Tool v4"
ui_print " Web UI edition"
ui_print "*******************************"
case "$ARCH" in
  arm64) A=arm64 ;;
  arm)   A=arm ;;
  x64)   A=x64 ;;
  *) abort "! Unsupported CPU architecture: $ARCH" ;;
esac
ui_print "- CPU: $ARCH"
mv -f "$MODPATH/bin/mkzip-$A" "$MODPATH/bin/mkzip"
rm -f "$MODPATH"/bin/mkzip-*
set_perm "$MODPATH/bin/mkzip" 0 0 0755
for f in action.sh backup-all.sh run-httpd.sh watchdog.sh uninstall.sh lib.sh; do set_perm "$MODPATH/$f" 0 0 0755; done
set_perm "$MODPATH/webroot/cgi-bin/api.sh" 0 0 0755
ui_print "- Done. Open this module and press Action."
ui_print "  (needs busybox with httpd: Magisk/KernelSU have one)"
