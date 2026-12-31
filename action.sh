#!/system/bin/sh
# Starts the local backup web UI and opens it in the browser.
case "$0" in */*) MODDIR=${0%/*} ;; *) MODDIR=$(pwd) ;; esac
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR=/data/adb/modules/magisk_module_backup_tool
RUN=/data/adb/mbt
mkdir -p "$RUN"
[ "$(id -u)" = 0 ] || { echo "Root is required."; exit 1; }
chmod 755 "$MODDIR/webroot/cgi-bin/api.sh" "$MODDIR/run-httpd.sh" "$MODDIR/watchdog.sh" "$MODDIR/bin/mkzip" 2>/dev/null

# stop a previous instance
for f in httpd.pid watchdog.pid; do
  [ -f "$RUN/$f" ] && kill "$(cat "$RUN/$f")" 2>/dev/null
done

# find a busybox that has httpd
BB=
for c in /data/adb/magisk/busybox /data/adb/ksu/bin/busybox /data/adb/modules/busybox-ndk/system/xbin/busybox \
         /data/adb/modules/busybox-ndk/system/bin/busybox /system/xbin/busybox /system/bin/busybox "$(command -v busybox 2>/dev/null)"; do
  [ -n "$c" ] && [ -x "$c" ] && "$c" --list 2>/dev/null | grep -qx httpd && { BB=$c; break; }
done
if [ -z "$BB" ]; then
  echo "No busybox with 'httpd' was found."
  echo "Install the 'Busybox for Android NDK' module and try again."
  exit 1
fi
SETSID=
if "$BB" --list 2>/dev/null | grep -qx setsid; then SETSID="$BB setsid"
elif command -v setsid >/dev/null 2>&1; then SETSID=setsid; fi
echo "- detach helper: ${SETSID:-none (server may stop when Action closes)}"

TOKEN=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
PORT=8765; OK=0
while [ $PORT -le 8790 ]; do
  cat > "$RUN/env.sh" <<ENV
MODDIR='$MODDIR'
BB='$BB'
PORT=$PORT
TOKEN=$TOKEN
MODULES_DIR='${MODULES_DIR:-/data/adb/modules}'
PATH="/system/bin:/system/xbin:\$PATH:${BB%/*}"
export PATH
ENV
  chmod 600 "$RUN/env.sh"
  rm -f "$RUN/httpd.pid"
  ( nohup $SETSID sh "$MODDIR/run-httpd.sh" >"$RUN/httpd.log" 2>&1 </dev/null & )
  sleep 1
  P=$(cat "$RUN/httpd.pid" 2>/dev/null)
  if [ -n "$P" ] && kill -0 "$P" 2>/dev/null; then OK=1; break; fi
  PORT=$((PORT + 1))
done
if [ $OK != 1 ]; then echo "Could not start the web server:"; cat "$RUN/httpd.log"; exit 1; fi
date +%s > "$RUN/last"
( nohup $SETSID sh "$MODDIR/watchdog.sh" >/dev/null 2>&1 </dev/null & )

# self-test: ask the server for the module list and show the real error here if it fails
if "$BB" --list 2>/dev/null | grep -qx wget; then
  R=$("$BB" wget -q -T 10 -O - "http://127.0.0.1:$PORT/cgi-bin/api.sh?a=list&t=$TOKEN" 2>&1 | head -c 300)
  case $R in
    '{"ok":true'*) echo "Self-test OK" ;;
    *) echo "Self-test FAILED. Server replied:"; echo "${R:-(nothing)}"
       echo "--- httpd.log"; tail -n 8 "$RUN/httpd.log" 2>/dev/null
       echo "--- api.err"; tail -n 8 "$RUN/api.err" 2>/dev/null ;;
  esac
fi

URL="http://127.0.0.1:$PORT/?t=$TOKEN"
sleep 2
P=$(cat "$RUN/httpd.pid" 2>/dev/null)
if [ -n "$P" ] && kill -0 "$P" 2>/dev/null; then echo "Server alive (pid $P)"; else echo "Server DIED right after start:"; tail -n 5 "$RUN/httpd.log"; fi
echo "Backup web UI is running:"
echo "$URL"
echo "(stops by itself after 15 min idle)"
am start --user 0 -a android.intent.action.VIEW -d "$URL" >/dev/null 2>&1 || am start -a android.intent.action.VIEW -d "$URL" >/dev/null 2>&1 || echo "Open the address above in your browser."
exit 0
