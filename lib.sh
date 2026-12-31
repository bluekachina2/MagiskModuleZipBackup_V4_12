# Shared helpers (POSIX sh, works in Android sh / busybox ash / dash).
# Callers must set MODDIR before sourcing.
RUN=/data/adb/mbt
: "${MODULES_DIR:=/data/adb/modules}"
DEFAULT_BACKUP_DIR=/storage/emulated/0/Magisk_Module_Backups
MKZIP="$MODDIR/bin/mkzip"
: "${ADB_DIR:=/data/adb}"

valid_pkg() {
  case $1 in ''|.*|*.|*[!A-Za-z0-9._]*) return 1 ;; *.*) return 0 ;; esac
  return 1
}
# Guess the app a module patches. Prints a name only if exactly one user-installed
# app matches, so debloaters and multi-app modules are left alone.
auto_pkg() { # module_id
  _md="$MODULES_DIR/$1"
  _c=$(cat "$_md/config" "$_md"/*.sh 2>/dev/null |
    sed -nE 's/^[[:space:]]*(PKG_NAME|PKG|PACKAGE_NAME|PACKAGE)=["'\'']?([A-Za-z0-9._]+).*/\2/p')
  if [ -z "$_c" ] && cat "$_md"/*.sh 2>/dev/null | grep -qE 'base\.apk|pm path'; then
    _c=$(cat "$_md"/*.sh 2>/dev/null | grep -oE '(com|org|net|tv|app|io|me)(\.[A-Za-z0-9_]+)+')
  fi
  _hit=
  for _k in $(printf '%s\n' $_c | sort -u); do
    valid_pkg "$_k" || continue
    apk_paths "$_k" | grep -q '^/data/app/' || continue
    [ -z "$_hit" ] || return 0
    _hit=$_k
  done
  [ -z "$_hit" ] || echo "$_hit"
}
# A manual setting wins ("none" switches it off); otherwise detect.
pkg_of() {
  if [ -f "$RUN/pkg.$1" ]; then
    _s=$(head -n1 "$RUN/pkg.$1"); [ "$_s" = none ] || echo "$_s"
  else auto_pkg "$1"; fi
}
apk_paths() { pm path "$1" 2>/dev/null | sed -n 's/^package://p' | tr -d '\r'; }

# Append the steps that reinstall the saved APKs to restore script $3.
make_apk_restore() { # package versionCode script
  {
    echo "PKG=$(shq "$1"); VC=$(shq "$2")"
    cat <<'EOS'
CUR=$(dumpsys package "$PKG" 2>/dev/null | grep -m1 -o 'versionCode=[0-9]*' | cut -d= -f2)
if [ "$CUR" = "$VC" ]; then
  ui_print "- $PKG $VC is already installed"
else
  [ "$BOOTMODE" = true ] || abort "! Flash this zip from the Magisk/KernelSU app"
  ui_print "- Installing $PKG ($VC)"
  SID=$(pm install-create -r | grep -o '[0-9][0-9]*' | head -n1)
  [ -n "$SID" ] || abort "! Could not start an install session"
  for A in "$MODPATH"/mbt_apks/*.apk; do
    cat "$A" | pm install-write -S "$(stat -c %s "$A")" "$SID" "${A##*/}" - >/dev/null ||
      { pm install-abandon "$SID"; abort "! Could not send ${A##*/}"; }
  done
  R=$(pm install-commit "$SID" 2>&1)
  case $R in *Success*) ;; *) abort "! Install failed: $R (uninstall the current app and flash again)" ;; esac
fi
# Patched-APK modules need the stock native libs unpacked next to the app.
APPDIR=$(pm path "$PKG" 2>/dev/null | head -n1 | tr -d '\r'); APPDIR=${APPDIR#package:}; APPDIR=${APPDIR%/*}
ABI=$(getprop ro.product.cpu.abi)
case $ABI in arm64*) LIBD=arm64 ;; armeabi*) LIBD=arm ;; *) LIBD=$ABI ;; esac
if [ -n "$APPDIR" ] && [ -z "$(ls -A "$APPDIR/lib/$LIBD" 2>/dev/null)" ] &&
   unzip -l "$MODPATH/mbt_apks/base.apk" 2>/dev/null | grep -q " lib/$ABI/"; then
  ui_print "- Extracting native libs"
  mkdir -p "$APPDIR/lib/$LIBD"
  unzip -o -j "$MODPATH/mbt_apks/base.apk" "lib/$ABI/*" -d "$APPDIR/lib/$LIBD" >/dev/null || abort "! Could not extract native libs"
  set_perm_recursive "$APPDIR/lib" 1000 1000 755 755 u:object_r:apk_data_file:s0
fi
rm -rf "$MODPATH/mbt_apks"
EOS
  } >> "$3"
}

# List large files / APKs that a module keeps OUTSIDE its own folder
# (e.g. ReVanced/Morphe builds: /data/adb/rvhc/<id>.apk).
find_payloads() { # module_dir
  _id=${1##*/}
  {
    echo "$ADB_DIR/rvhc/$_id.apk"
    # APKs elsewhere under /data/adb named after the module or its mapped app.
    _p=$(pkg_of "$_id"); _p=${_p:-//none}
    find "$ADB_DIR" -maxdepth 4 -type f -name '*.apk' 2>/dev/null | while IFS= read -r _a; do
      _b=${_a##*/}; _d=${_a%/*}; _d=${_d##*/}
      case $_b in "$_id".apk|"$_id"[-_]*.apk|"$_p".apk|"$_p"[-_]*.apk) echo "$_a"; continue ;; esac
      case $_d in "$_id"|"$_p") echo "$_a" ;; esac
    done
    cat "$1"/*.sh 2>/dev/null |
      sed -e "s|\${MODDIR##\*/}|$_id|g" -e "s|\${MODPATH##\*/}|$_id|g" \
          -e "s|\${MODID}|$_id|g" -e "s|\$MODID|$_id|g" |
      grep -oE "$ADB_DIR/[A-Za-z0-9._/-]+"
  } | sort -u | while IFS= read -r _f; do
    case $_f in
      *..*|*.db|*.log) continue ;;
      "$ADB_DIR"/modules/*|"$ADB_DIR"/modules_update/*|"$ADB_DIR"/magisk/*|"$ADB_DIR"/ksu/*|"$ADB_DIR"/ap/*|"$ADB_DIR"/mbt/*) continue ;;
    esac
    [ -f "$_f" ] || continue
    case $_f in *.apk) ;; *) [ "$(stat -c %s "$_f")" -gt 1048576 ] || continue ;; esac
    echo "$_f"
  done
}

# Normalise a user supplied path; only /storage/... is allowed.
norm_path() {
  _p=$1
  case $_p in
    /sdcard) _p=/storage/emulated/0 ;;
    /sdcard/*) _p=/storage/emulated/0/${_p#/sdcard/} ;;
  esac
  _p=$(printf '%s' "$_p" | sed 's#//*#/#g;s#/$##')
  case $_p in /storage|/storage/*) ;; *) return 1 ;; esac
  case "$_p/" in */../*|*/./*) return 1 ;; esac
  case $_p in *[[:cntrl:]]*) return 1 ;; esac
  NORM=$_p
}

load_settings() {
  BACKUP_DIR=$DEFAULT_BACKUP_DIR
  if [ -f "$RUN/backup_dir" ]; then
    _d=$(head -n1 "$RUN/backup_dir" 2>/dev/null | tr -d '\r')
    if norm_path "$_d" && [ "$NORM" != /storage ]; then BACKUP_DIR=$NORM; fi
  fi
}

# Decode %XX sequences (pure shell, no printf \x needed).
urldecode() {
  _s=$1; _o=
  while :; do
    case $_s in
      *%[0-9A-Fa-f][0-9A-Fa-f]*)
        _pre=${_s%%\%[0-9A-Fa-f][0-9A-Fa-f]*}
        _rest=${_s#"$_pre"%}
        _hex=${_rest%"${_rest#??}"}
        _rest=${_rest#??}
        _o="$_o$_pre$(printf "\\$(printf '%03o' "$((0x$_hex))")")"
        _s=$_rest ;;
      *) _o=$_o$_s; break ;;
    esac
  done
  printf '%s' "$_o"
}

json_str() {
  _j=$(printf '%s' "$1" | tr -d '[:cntrl:]' | sed 's/\\/\\\\/g;s/"/\\"/g')
  printf '"%s"' "$_j"
}

prop() { # file key
  grep -m1 "^$2=" "$1" 2>/dev/null | cut -d= -f2- | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

safe_name() {
  printf '%s' "$1" | tr -d '[:cntrl:]' | sed 's#[/\\:*?"<>|]##g;s/^[[:space:]]*//;s/[[:space:]]*$//'
}

valid_id() {
  case $1 in ''|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  return 0
}

is_module() {
  _m=$1
  case ${_m##*/} in lost+found) return 1 ;; esac
  [ -f "$_m/module.prop" ] || [ -d "$_m/system" ] || [ -d "$_m/vendor" ] || [ -d "$_m/product" ] ||
  [ -d "$_m/system_ext" ] || [ -f "$_m/service.sh" ] || [ -f "$_m/post-fs-data.sh" ] ||
  [ -f "$_m/system.prop" ] || [ -f "$_m/customize.sh" ]
}

analyze_compat() {
  _m=$1; COMPAT=universal; REASON="Universal module"
  if [ -f "$_m/system.prop" ] && grep -qE '(ro\.product|ro\.build|persist\.vendor)' "$_m/system.prop" 2>/dev/null; then
    COMPAT=device_specific; REASON="Contains device-specific properties"
  elif [ -f "$_m/service.sh" ] && grep -qE '(/proc/|/sys/|/dev/|chmod|chown|insmod|rmmod)' "$_m/service.sh" 2>/dev/null; then
    COMPAT=device_specific; REASON="Contains kernel/system operations"
  elif [ -d "$_m/system/vendor" ] || [ -d "$_m/system/etc" ]; then
    COMPAT=caution; REASON="Contains system files; use with caution"
  elif [ -f "$_m/customize.sh" ] && grep -qE '(mount|umount|busybox|toolbox)' "$_m/customize.sh" 2>/dev/null; then
    COMPAT=caution; REASON="Contains system mount operations"
  fi
}

# Fills M_* variables for the module directory named $1 (no pipe-delimited records).
load_module() {
  M_DIR=$1; _m="$MODULES_DIR/$1"; _pp="$_m/module.prop"
  M_ID=$(prop "$_pp" id); M_NAME=$(prop "$_pp" name); M_VER=$(prop "$_pp" version)
  M_VCODE=$(prop "$_pp" versionCode); M_AUTHOR=$(prop "$_pp" author); M_DESC=$(prop "$_pp" description)
  [ -n "$M_ID" ] || M_ID=$M_DIR
  [ -n "$M_NAME" ] || M_NAME=$M_DIR
  analyze_compat "$_m"
  case $COMPAT in
    universal) M_LABEL="[Universal]" ;;
    caution) M_LABEL="[Caution]" ;;
    device_specific) M_LABEL="[Device-Specific]" ;;
    *) M_LABEL="[Unknown]" ;;
  esac
  _v=$M_VER; [ -n "$_v" ] || _v=$M_VCODE
  _sn=$(safe_name "$M_NAME"); _sv=$(safe_name "$_v")
  [ -n "$_sn" ] || _sn=$M_DIR
  if [ -n "$_sv" ]; then M_FILE="${_sn}_${_sv}${M_LABEL}.zip"; else M_FILE="${_sn}${M_LABEL}.zip"; fi
  _len=$(printf '%s' "$M_FILE" | wc -c | tr -dc '0-9')
  if [ "${_len:-0}" -gt 200 ]; then
    if [ -n "$_sv" ]; then M_FILE="${M_DIR}_${_sv}${M_LABEL}.zip"; else M_FILE="${M_DIR}${M_LABEL}.zip"; fi
  fi
  M_ENABLED=true; [ -f "$_m/disable" ] && M_ENABLED=false
  M_REMOVE=false; [ -f "$_m/remove" ] && M_REMOVE=true
}

detect_manager() {
  if [ -d /data/adb/ksu ] || [ -f /data/adb/ksud ] || [ -d /data/adb/kernelsu ]; then MANAGER="KernelSU"
  elif [ -d /data/adb/ksu_next ]; then MANAGER="KernelSU Next"
  elif [ -d /data/adb/magisk ] || [ -f /data/adb/magisk.db ]; then
    if grep -q alpha /data/adb/magisk/util_functions.sh 2>/dev/null; then MANAGER="Magisk Alpha"; else MANAGER="Magisk"; fi
  else MANAGER="Unknown"; fi
}

# Single-quote a string for use inside the generated restore script.
shq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# Write a customize.sh that puts back what the zip cannot store: symlinks,
# whiteout files (char 0:0) and executable bits.
make_restore() { # module_dir output_file [package versionCode]
  (
    cd "$1" || exit 1
    echo '# Generated by Magisk Module Backup Tool'
    echo 'ui_print "- Restoring a backup of an installed module"'
    echo 'ui_print "  The original installer script will NOT run"'
    echo 'rm -f "$MODPATH/disable" "$MODPATH/remove" "$MODPATH/update"'
    find . -type l | while IFS= read -r f; do
      f=${f#./}; t=$(readlink "$f")
      case "$f:$t" in
        system/vendor:../vendor|system/product:../product|system/system_ext:../system_ext|system/odm:../odm)
          # Undo the installer's partition split; the installer redoes it.
          p=${f#system/}
          echo "if [ -d \"\$MODPATH/$p\" ] && [ ! -e \"\$MODPATH/$f\" ]; then mkdir -p \"\$MODPATH/system\"; mv \"\$MODPATH/$p\" \"\$MODPATH/$f\"; fi" >&3 ;;
        *)
          d=.; case $f in */*) d=${f%/*} ;; esac
          echo "mkdir -p \"\$MODPATH\"/$(shq "$d"); ln -sfn $(shq "$t") \"\$MODPATH\"/$(shq "$f")" ;;
      esac
    done
    find . -type f -perm -100 | while IFS= read -r f; do
      echo "chmod 0755 \"\$MODPATH\"/$(shq "${f#./}")"
    done > "$2.x"
    find . -type c | while IFS= read -r f; do
      f=${f#./}; d=.; case $f in */*) d=${f%/*} ;; esac
      echo "mkdir -p \"\$MODPATH\"/$(shq "$d"); mknod \"\$MODPATH\"/$(shq "$f") c 0 0"
    done >> "$2.x"
  ) > "$2.l" 3> "$2.m" || return 1
  # partition folders are moved back last, after everything inside them exists
  cat "$2.l" "$2.x" "$2.m" > "$2"
  rm -f "$2.l" "$2.x" "$2.m"
  [ -z "$3" ] || make_apk_restore "$3" "$4" "$2"
}

# Estimated backup size in KB: module folder + outside files + stock app APKs.
est_kb() { # module_dir_name
  _src="$MODULES_DIR/$1"
  _sum=$(du -sk "$_src" 2>/dev/null | cut -f1); case $_sum in ''|*[!0-9]*) _sum=0 ;; esac
  for _f in $(find_payloads "$_src"); do
    _s=$(stat -c %s "$_f" 2>/dev/null); _sum=$((_sum + ${_s:-0} / 1024))
  done
  _k=$(pkg_of "$1")
  if [ -n "$_k" ]; then
    for _f in $(apk_paths "$_k"); do
      _s=
      if grep -qF " $_f " /proc/mounts; then
        # Patched APK mounted on top: measure the stock file underneath.
        _u="$RUN/est.$$"; mkdir -p "$_u"
        if mount -o bind "${_f%/*}" "$_u" 2>/dev/null; then
          _s=$(stat -c %s "$_u/${_f##*/}" 2>/dev/null); umount "$_u"
        fi
        rmdir "$_u" 2>/dev/null
      fi
      [ -n "$_s" ] || _s=$(stat -c %s "$_f" 2>/dev/null)
      _sum=$((_sum + ${_s:-0} / 1024))
    done
  fi
  echo "$_sum"
}

_unbind() { [ -z "$_under" ] || { umount "$_under" && rmdir "$_under"; }; _under=; }

# Zip module $1 into $BACKUP_DIR. Sets BK_SIZE / BK_ERR.
backup_module() {
  BK_ERR=; BK_SIZE=0
  load_module "$1"
  mkdir -p "$BACKUP_DIR" 2>/dev/null || { BK_ERR="Cannot create $BACKUP_DIR"; return 1; }
  [ -x "$MKZIP" ] || { BK_ERR="Bundled zip tool is missing or not executable"; return 1; }
  _tmp="$BACKUP_DIR/.${M_FILE}.part"; _errf="$RUN/mkzip.err.$$"
  _rs="$RUN/restore.$$"
  _src="$MODULES_DIR/$1"; _stage=
  _pl=$(find_payloads "$_src")
  _pkg=$(pkg_of "$1"); _apks=; _vc=; _under=
  if [ -n "$_pkg" ]; then
    _apks=$(apk_paths "$_pkg")
    [ -n "$_apks" ] || { BK_ERR="App $_pkg is not installed"; return 1; }
    _vc=$(dumpsys package "$_pkg" 2>/dev/null | grep -m1 -o 'versionCode=[0-9]*' | cut -d= -f2)
  fi
  set --
  for _f in $_apks; do
    case $_f in /data/app/*|"$ADB_DIR"/*) ;; *)
      [ -n "$TEST_APKS" ] || { _unbind; BK_ERR="$_pkg is a ROM system app; its APK cannot be restored this way"; return 1; } ;;
    esac
    _r=$_f
    # A patched APK mounted over the stock one: read the file underneath.
    if grep -qF " $_f " /proc/mounts; then
      if [ -z "$_under" ]; then
        _under="$RUN/under.$$"; mkdir -p "$_under"
        mount -o bind "${_f%/*}" "$_under" || { rmdir "$_under"; BK_ERR="Cannot read the stock APK under the mount"; return 1; }
      fi
      _r="$_under/${_f##*/}"
    fi
    set -- "$@" "mbt_apks/${_f##*/}=$_r"
  done
  if [ -n "$_pl$_apks" ]; then
    # External files: the original installer can't put them back, so replace it.
    make_restore "$_src" "$_rs" ${_apks:+"$_pkg" "$_vc"} || { _unbind; BK_ERR="Cannot create restore script"; return 1; }
    _n=0
    for _f in $_pl; do
      set -- "$@" "mbt_payload/$_n=$_f"
      {
        echo "mkdir -p $(shq "${_f%/*}")"
        echo "mv -f \"\$MODPATH/mbt_payload/$_n\" $(shq "$_f") || abort \"! Could not restore $_f\""
        echo "chmod 0644 $(shq "$_f")"
        case $_f in *.apk) echo "chown 1000:1000 $(shq "$_f"); chcon u:object_r:apk_data_file:s0 $(shq "$_f")" ;; esac
      } >> "$_rs"
      _n=$((_n + 1))
    done
    echo 'rm -rf "$MODPATH/mbt_payload"' >> "$_rs"
    echo 'ui_print "- Restore finished. Reboot to activate the module."' >> "$_rs"
    # mkzip keeps the folder's customize.sh over ours, so zip a copy without it.
    if [ -f "$_src/customize.sh" ]; then
      _stage="$RUN/stage.$$"
      rm -rf "$_stage"
      cp -a "$_src" "$_stage" && rm -f "$_stage/customize.sh" || { rm -rf "$_stage"; _unbind; BK_ERR="Cannot stage module"; return 1; }
      _src=$_stage
    fi
    set -- "$@" "customize.sh=$_rs"
  elif [ ! -f "$_src/customize.sh" ]; then
    # A module that still ships its own customize.sh keeps it.
    make_restore "$_src" "$_rs" || { BK_ERR="Cannot create restore script"; return 1; }
    set -- "customize.sh=$_rs"
  fi
  if "$MKZIP" "$_tmp" "$_src" "$@" \
       "META-INF/com/google/android/update-binary=$MODDIR/template/update-binary" \
       "META-INF/com/google/android/updater-script=$MODDIR/template/updater-script" 2>"$_errf" &&
     mv -f "$_tmp" "$BACKUP_DIR/$M_FILE" 2>>"$_errf"; then
    BK_SIZE=$(stat -c %s "$BACKUP_DIR/$M_FILE" 2>/dev/null || echo 0)
    _unbind; rm -f "$_errf" "$_rs"; [ -z "$_stage" ] || rm -rf "$_stage"; return 0
  fi
  BK_ERR=$(head -c 300 "$_errf" 2>/dev/null | tr -d '[:cntrl:]')
  [ -n "$BK_ERR" ] || BK_ERR="Zip creation failed"
  _unbind; rm -f "$_tmp" "$_errf" "$_rs"; [ -z "$_stage" ] || rm -rf "$_stage"; return 1
}
