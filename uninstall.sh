#!/system/bin/sh
for f in httpd.pid watchdog.pid; do [ -f /data/adb/mbt/$f ] && kill "$(cat /data/adb/mbt/$f)" 2>/dev/null; done
rm -rf /data/adb/mbt
