#!/system/bin/sh
# Stops the web server after 15 minutes without requests.
RUN=/data/adb/mbt
echo $$ > "$RUN/watchdog.pid"
while :; do
  sleep 20
  P=$(cat "$RUN/httpd.pid" 2>/dev/null)
  [ -n "$P" ] && kill -0 "$P" 2>/dev/null || exit 0
  L=$(cat "$RUN/last" 2>/dev/null); NOW=$(date +%s)
  case $L$NOW in ''|*[!0-9]*) continue ;; esac
  if [ $((NOW - L)) -gt 900 ]; then kill "$P" 2>/dev/null; exit 0; fi
done
