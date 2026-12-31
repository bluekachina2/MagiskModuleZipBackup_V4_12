#!/system/bin/sh
RUN=/data/adb/mbt
. "$RUN/env.sh" || exit 1
trap '' HUP INT PIPE
"$BB" httpd -f -vv -p "127.0.0.1:$PORT" -h "$MODDIR/webroot" &
P=$!
echo $P > "$RUN/httpd.pid"
wait $P
echo "httpd exited rc=$? at $(date)" >> "$RUN/httpd.log"
