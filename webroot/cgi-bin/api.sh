#!/system/bin/sh
RUN=/data/adb/mbt
mkdir -p "$RUN/tmp" 2>/dev/null
# keep CGI stderr in a log so failures can be diagnosed (guarded: a failing exec would kill the shell)
if [ -d "$RUN" ] && [ -w "$RUN" ]; then
  [ -f "$RUN/api.err" ] && [ "$(stat -c %s "$RUN/api.err" 2>/dev/null || echo 0)" -gt 65536 ] && : > "$RUN/api.err"
  exec 2>>"$RUN/api.err"
fi
if [ "${KSU_WEBUI:-0}" = 1 ]; then
  # KernelSU WebUI calls this script directly through its root JS bridge: no web server, no
  # Action button needed. Do not reuse a stale token/session from env.sh.
  MODDIR=${MODDIR:-/data/adb/modules/magisk_module_backup_tool}
  BB=; TOKEN=ksu-webui
  PATH="/system/bin:/system/xbin:$PATH"; export PATH
  cd "$RUN/tmp" 2>/dev/null
elif ! . "$RUN/env.sh" 2>/dev/null; then
  printf 'Status: 503 Service Unavailable\r\nContent-Type: text/plain\r\n\r\nServer not initialised\r\n'; exit 0
fi
case $MODDIR in /*) ;; *) MODDIR=/data/adb/modules/magisk_module_backup_tool ;; esac
. "$MODDIR/lib.sh"
load_settings

hdr_json() { printf 'Content-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\n\r\n'; }
fail() { printf 'Status: %s\r\n' "${2:-400 Bad Request}"; hdr_json; printf '{"ok":false,"error":%s}' "$(json_str "$1")"; exit 0; }

# --- query string ---
Q_A=; Q_T=; Q_DIR=; Q_P=; Q_N=; Q_PKG=
_old=$IFS; IFS='&'
for _kv in $QUERY_STRING; do
  case $_kv in a=*) Q_A=${_kv#a=} ;; t=*) Q_T=${_kv#t=} ;; dir=*) Q_DIR=${_kv#dir=} ;; p=*) Q_P=${_kv#p=} ;; n=*) Q_N=${_kv#n=} ;; pkg=*) Q_PKG=${_kv#pkg=} ;; esac
done
IFS=$_old

# --- auth: token + local Host header (blocks DNS rebinding) ---
case ${HTTP_HOST:-127.0.0.1} in 127.0.0.1|127.0.0.1:*|localhost|localhost:*) ;; *) fail "Bad host" "403 Forbidden" ;; esac
[ -n "$TOKEN" ] && [ "$Q_T" = "$TOKEN" ] || fail "Invalid or missing token. Open the page from the module's Action button." "403 Forbidden"
date +%s > "$RUN/last" 2>/dev/null

need_module() {
  valid_id "$Q_DIR" && [ -d "$MODULES_DIR/$Q_DIR" ] || fail "Unknown module"
}

case $Q_A in
ping) hdr_json; printf '{"ok":true}' ;;

diag)
  hdr_json
  _miss=
  for _t in tr sed grep cut du stat head tail od wc date mkdir mv rm cat; do
    command -v "$_t" >/dev/null 2>&1 || _miss="$_miss $_t"
  done
  _ctx=$(cat /proc/self/attr/current 2>/dev/null)
  _n=0; for _p in "$MODULES_DIR"/*; do [ -d "$_p" ] && _n=$((_n + 1)); done
  _ae=$(tail -n 8 "$RUN/api.err" 2>/dev/null | tr '\n' '|')
  _hl=$(tail -n 8 "$RUN/httpd.log" 2>/dev/null | tr '\n' '|')
  _zt=false; [ -x "$MKZIP" ] && _zt=true
  printf '{"ok":true,"shell":%s,"uid":%s,"selinux":%s,"path":%s,"missing_tools":%s,"module_dirs":%s,"zip_tool":%s,"modules_dir":%s,"busybox":%s,"api_err":%s,"httpd_log":%s}' \
    "$(json_str "${KSH_VERSION:-${BASH_VERSION:-unknown}}")" "$(json_str "$(id -u 2>&1)")" "$(json_str "$_ctx")" "$(json_str "$PATH")" \
    "$(json_str "$_miss")" "$_n" "$_zt" "$(json_str "$MODULES_DIR")" "$(json_str "$BB")" "$(json_str "$_ae")" "$(json_str "$_hl")" ;;

list)
  detect_manager; hdr_json
  _zt=false; [ -x "$MKZIP" ] && _zt=true
  printf '{"ok":true,"manager":%s,"backup_dir":%s,"zip_tool":%s,"modules":[' "$(json_str "$MANAGER")" "$(json_str "$BACKUP_DIR")" "$_zt"
  _first=1
  for _p in "$MODULES_DIR"/*; do
    [ -d "$_p" ] || continue
    is_module "$_p" || continue
    _d=${_p##*/}
    valid_id "$_d" || continue
    load_module "$_d"
    _kb=$(est_kb "$_d"); _pkg=$(pkg_of "$_d")
    _bk=false; _bs=0
    if [ -f "$BACKUP_DIR/$M_FILE" ]; then _bk=true; _bs=$(stat -c %s "$BACKUP_DIR/$M_FILE" 2>/dev/null || echo 0); fi
    [ $_first = 1 ] || printf ','
    _first=0
    printf '{"dir":%s,"id":%s,"name":%s,"version":%s,"versionCode":%s,"author":%s,"description":%s,' \
      "$(json_str "$M_DIR")" "$(json_str "$M_ID")" "$(json_str "$M_NAME")" "$(json_str "$M_VER")" "$(json_str "$M_VCODE")" "$(json_str "$M_AUTHOR")" "$(json_str "$M_DESC")"
    printf '"pkg":%s,' "$(json_str "$_pkg")"
    printf '"compat":%s,"reason":%s,"file":%s,"size_kb":%s,"enabled":%s,"remove":%s,"backed_up":%s,"backup_size":%s}' \
      "$(json_str "$COMPAT")" "$(json_str "$REASON")" "$(json_str "$M_FILE")" "$_kb" "$M_ENABLED" "$M_REMOVE" "$_bk" "$_bs"
  done
  printf ']}' ;;

setpkg)
  need_module
  if [ -z "$Q_PKG" ]; then rm -f "$RUN/pkg.$Q_DIR"
  elif [ "$Q_PKG" = none ]; then echo none > "$RUN/pkg.$Q_DIR"
  else
    valid_pkg "$Q_PKG" || fail "Invalid package name"
    [ -n "$(apk_paths "$Q_PKG")" ] || fail "That app is not installed"
    printf '%s\n' "$Q_PKG" > "$RUN/pkg.$Q_DIR"
  fi
  hdr_json; printf '{"ok":true}' ;;

backup)
  need_module
  hdr_json
  if backup_module "$Q_DIR"; then
    printf '{"ok":true,"file":%s,"size":%s,"dir":%s}' "$(json_str "$M_FILE")" "$BK_SIZE" "$(json_str "$BACKUP_DIR")"
  else
    printf '{"ok":false,"error":%s}' "$(json_str "$BK_ERR")"
  fi ;;

dl)
  need_module
  load_module "$Q_DIR"
  _f="$BACKUP_DIR/$M_FILE"
  [ -f "$_f" ] || fail "Not backed up yet" "404 Not Found"
  printf 'Content-Type: application/zip\r\nContent-Length: %s\r\nContent-Disposition: attachment; filename="%s"\r\nCache-Control: no-store\r\n\r\n' \
    "$(stat -c %s "$_f")" "$M_FILE"
  cat "$_f" ;;

ls)
  _p=$(urldecode "$Q_P"); [ -n "$_p" ] || _p=$BACKUP_DIR
  norm_path "$_p" || fail "Only folders under /storage can be used"
  _p=$NORM
  while [ ! -d "$_p" ] && [ "$_p" != /storage ]; do _p=${_p%/*}; [ -n "$_p" ] || _p=/storage; done
  _par=${_p%/*}; [ "$_p" = /storage ] && _par=
  _w=false; [ -w "$_p" ] && [ "$_p" != /storage ] && _w=true
  hdr_json
  printf '{"ok":true,"path":%s,"parent":%s,"writable":%s,"dirs":[' "$(json_str "$_p")" "$(json_str "$_par")" "$_w"
  _first=1
  for _x in "$_p"/*/; do
    [ -d "$_x" ] || continue
    _n=${_x%/}; _n=${_n##*/}
    [ $_first = 1 ] || printf ','; _first=0
    json_str "$_n"
  done
  printf '],"roots":[{"label":"Internal storage","path":"/storage/emulated/0"}'
  [ -d /storage/emulated/0/Download ] && printf ',{"label":"Downloads","path":"/storage/emulated/0/Download"}'
  for _v in /storage/*; do
    [ -d "$_v" ] || continue
    case ${_v##*/} in emulated|self) continue ;; esac
    printf ',{"label":%s,"path":%s}' "$(json_str "SD card / USB (${_v##*/})")" "$(json_str "$_v")"
  done
  printf ']}' ;;

mkdir)
  _p=$(urldecode "$Q_P"); _n=$(urldecode "$Q_N")
  norm_path "$_p" || fail "Only folders under /storage can be used"
  case $_n in ''|.|..|*/*|*[[:cntrl:]]*) fail "Invalid folder name" ;; esac
  [ "$NORM" != /storage ] || fail "Cannot create a folder here"
  mkdir -p "$NORM/$_n" 2>/dev/null || fail "Could not create folder"
  hdr_json; printf '{"ok":true,"path":%s}' "$(json_str "$NORM/$_n")" ;;

setdir)
  _p=$(urldecode "$Q_P")
  norm_path "$_p" || fail "Only folders under /storage can be used"
  [ "$NORM" != /storage ] || fail "Pick a folder inside a storage volume"
  mkdir -p "$NORM" 2>/dev/null || fail "Could not create folder"
  _t="$NORM/.mbt_write_test.$$"
  if ! : > "$_t" 2>/dev/null; then fail "That folder is not writable"; fi
  rm -f "$_t"
  printf '%s\n' "$NORM" > "$RUN/backup_dir"
  hdr_json; printf '{"ok":true,"path":%s}' "$(json_str "$NORM")" ;;

stop)
  hdr_json; printf '{"ok":true}'
  ( sleep 1; [ -f "$RUN/watchdog.pid" ] && kill "$(cat "$RUN/watchdog.pid")" 2>/dev/null; [ -f "$RUN/httpd.pid" ] && kill "$(cat "$RUN/httpd.pid")" 2>/dev/null ) >/dev/null 2>&1 &
  ;;

*) fail "Unknown action" ;;
esac
exit 0
