#!/usr/bin/env ash
# Exact SA6400 and DS3622xs+ scemd NULL-guard experiments; other kernel 4 models use baseline diagnostics.
BB_DIR="/tmp/nvmesystem-test.$$"
BB="$BB_DIR/busybox"
SCEMD=/usr/syno/bin/scemd
LOG=/tmp/nvmesystem-test.log
ORIGINAL=1a1a0cd4a9d2713e2a86c854993fbc416680943125f70f2a686712673e8769ee
PRODUCTION=2bd307967714eaea8d2e5bae3a4e3a6abb8d4a146b8630ba4554727f1a039e70
PATCHED=bce0fb64a9c08be2b3eed8335a2e9bc715faa69ad747ce03b1e6f61c1d017635
log() { echo "nvmesystem-test: $*" | tee -a "$LOG"; }
apply_kernel4_guard() {
  # Only exact binary profiles with independently checked branch and cave.
  case "$model:$build:${original_hash%% *}:${patched_hash%% *}" in
    'synology_broadwellnk_3622xs+:90080:66179d16b22b4bee032226c8dce7e95d2ee510131e68adb69d600e9b4c0d3588:7c97f32dc000bca0e8ba30d90ed661e2546cdba76d4a7d148f51b58ffe434c55')
      guard_site=437508; guard_cave=680456
      guard_code='\105\204\355\165\016\110\213\114\044\010\343\007\073\001\351\365\112\374\377\351\240\112\374\377'
      guard_jump='\351\377\264\003\000'
      guard_expected=1dd6531520db1f06aa4647e5538a94dae8dd9b28a206b6865c975bae76a32e22 ;;
    'synology_geminilake_920+:90080:43185e2e4811377f5fb9c78bdbb47d16f211d25c2c3b8fb297df08c5534b4a18:48f078edc5820ec15beb89b83833cf4493d1d00f711f9c353adf9bac834bd21b')
      guard_site=374628; guard_cave=115368
      guard_code='\105\204\355\165\016\110\213\114\044\010\343\007\073\001\351\265\364\003\000\351\140\364\003\000'
      guard_jump='\351\077\013\374\377'
      guard_expected=3039613ca8a4e46111d8a95411eddcb8d2686199b1574511b8974668a50e7ffb ;;
    *) log 'comparison=kernel4-baseline; no matching NULL guard profile'; return 0 ;;
  esac
  case " $(cat /proc/cmdline) " in
    *' nvme_observe_original=1 '*) log "comparison=production $model $build; NULL guard not applied"; return 0 ;;
  esac
  [ "$("$BB" stat -c %h "$SCEMD")" = 1 ] || { log 'ERROR: scemd has multiple hard links'; return 1; }
  tmp="${SCEMD}.nvmesystem-test.$$"
  cp -p "$SCEMD" "$tmp" || { log 'ERROR: copy failed'; return 1; }
  printf '%b' "$guard_code" | "$BB" dd of="$tmp" bs=1 seek="$guard_cave" conv=notrunc 2>/dev/null || { log 'ERROR: guard write failed'; return 1; }
  printf '%b' "$guard_jump" | "$BB" dd of="$tmp" bs=1 seek="$guard_site" conv=notrunc 2>/dev/null || { log 'ERROR: branch write failed'; return 1; }
  guarded_hash=$("$BB" sha256sum "$tmp") || return 1
  [ "${guarded_hash%% *}" = "$guard_expected" ] || { log 'ERROR: kernel4 guarded hash mismatch'; return 1; }
  mv -f "$tmp" "$SCEMD" || { log 'ERROR: activation failed'; return 1; }
  log "comparison=guarded model=$model build=$build scemd_sha256=${guarded_hash%% *}; experimental NULL guard"
}
install_raid_observer() {
  target=/usr/syno/share/assemble_system_raid.sh
  saved=${target}.ms-observe-original
  helper=/usr/syno/share/get_installable_devices.sh
  helper_saved=${helper}.ms-observe-original
  [ -f ./raid-observe.sh ] && [ -f ./trace-command.sh ] && [ -f "$target" ] && [ ! -L "$target" ] && [ -f "$helper" ] && [ ! -L "$helper" ] || { log 'ERROR: md0 observer prerequisites unavailable'; return 1; }
  if [ -f "$saved" ]; then
    [ -f "$helper_saved" ] && { log 'md0 observer already installed'; return 0; }
    log 'ERROR: incomplete observer installation'
    return 1
  fi
  grep -q 'GetSortedExistingInstallableDevices' "$target" || { log 'ERROR: unrecognized md0 assembler'; return 1; }
  [ ! -e "$helper_saved" ] || { log 'ERROR: stale discovery helper backup'; return 1; }
  cp -p "$helper" "$helper_saved" || return 1
  tmp_helper="${helper}.ms-observe.$$"
  cp -p "$helper" "$tmp_helper" || { rm -f "$helper_saved"; return 1; }
  if ! awk '
    { a += gsub("/usr/syno/bin/synodiskport -installable_disk_list", "/bin/sh /exts/nvmesystem-test/trace-command.sh synodiskport -installable_disk_list");
      b += gsub("/usr/syno/bin/synodiskport -portcheck", "/bin/sh /exts/nvmesystem-test/trace-command.sh synodiskport -portcheck");
      c += gsub("/usr/syno/bin/synodiskport -part_name_get", "/bin/sh /exts/nvmesystem-test/trace-command.sh synodiskport -part_name_get");
      d += gsub("/usr/syno/bin/synocheckpartition", "/bin/sh /exts/nvmesystem-test/trace-command.sh synocheckpartition"); print }
    END { if (a != 1 || b != 1 || c != 1 || d != 1) exit 1 }
  ' "$helper_saved" >"$tmp_helper" || ! /bin/sh -n "$tmp_helper"; then
    rm -f "$tmp_helper" "$helper_saved"
    log 'ERROR: unsupported discovery helper layout; no changes made'
    return 1
  fi
  cp -p "$target" "$saved" || { rm -f "$tmp_helper" "$helper_saved"; return 1; }
  tmp_observer="${target}.ms-observe.$$"
  if ! cp ./raid-observe.sh "$tmp_observer" || ! chmod 755 "$tmp_observer" || ! mv -f "$tmp_helper" "$helper" || ! mv -f "$tmp_observer" "$target"; then
    [ ! -f "$helper_saved" ] || cp -p "$helper_saved" "$helper"
    rm -f "$tmp_observer" "$tmp_helper" "$saved" "$helper_saved"
    log 'ERROR: md0 observer setup failed; original assembler retained'
    return 1
  fi
  log 'md0 observer installed; original assembler retained'
}
if [ "$1" = late ]; then
  if [ -f "$LOG" ] && [ -d /tmpRoot/var/log ]; then cp -p "$LOG" /tmpRoot/var/log/nvmesystem-test.log; fi
  # The observer log lives in the junior ramdisk, which disappears after
  # switch_root. Copy it only after the observer has finished and before the
  # production late handler takes over. Diagnostics must not block DSM boot.
  observer_log=/var/log/nvme-md0-observe.log
  observer_dest=/tmpRoot/var/log/nvme-md0-observe.log
  observer_tmp="${observer_dest}.tmp.$$"
  if [ -f "$observer_log" ] && [ ! -L "$observer_log" ] && [ -d /tmpRoot/var/log ]; then
    if [ -e "$observer_tmp" ] || [ -L "$observer_tmp" ]; then
      echo 'nvmesystem-test: WARNING: diagnostic temporary path already exists; DSM log may be from an earlier boot' >&2
    elif (umask 077; cp "$observer_log" "$observer_tmp") &&
       chmod 600 "$observer_tmp" &&
       observer_source_hash=$(./busybox-static sha256sum "$observer_log") &&
       observer_copy_hash=$(./busybox-static sha256sum "$observer_tmp") &&
       [ -n "${observer_source_hash%% *}" ] &&
       [ "${observer_source_hash%% *}" = "${observer_copy_hash%% *}" ] &&
       mv -f "$observer_tmp" "$observer_dest"; then
      echo 'nvmesystem-test: junior md0 diagnostic log copied and verified for DSM'
    else
      rm -f "$observer_tmp"
      echo 'nvmesystem-test: WARNING: unable to copy or verify junior md0 diagnostic log; DSM log may be from an earlier boot' >&2
    fi
  else
    echo 'nvmesystem-test: WARNING: junior md0 diagnostic log unavailable; DSM log may be from an earlier boot' >&2
  fi
  exec /bin/sh ./production-install.sh "$@"
fi
[ "$1" = early ] || exec /bin/sh ./production-install.sh "$@"
[ -f ./busybox-static ] || { log 'ERROR: verifier unavailable'; exit 1; }
mkdir -m 700 "$BB_DIR" || { log 'ERROR: verifier directory setup failed'; exit 1; }
cp ./busybox-static "$BB" && chmod 700 "$BB" || { rm -rf "$BB_DIR"; log 'ERROR: verifier setup failed'; exit 1; }
trap 'rm -rf "$BB_DIR"; [ -z "${tmp:-}" ] || rm -f "$tmp"' EXIT HUP INT TERM
model=$(/bin/get_key_value /etc.defaults/synoinfo.conf unique 2>/dev/null)
build=$(/bin/get_key_value /etc.defaults/VERSION buildnumber 2>/dev/null)
case "$model" in
  synology_apollolake_918+|synology_geminilake_920+|synology_broadwellnk_3622xs+)
    [ -f "$SCEMD" ] && [ ! -L "$SCEMD" ] || { log 'ERROR: missing or symlink scemd'; exit 1; }
    original_hash=$("$BB" sha256sum "$SCEMD") || exit 1
    cp -p "$SCEMD" /tmp/nvmesystem-test-original-scemd || { log 'ERROR: cannot preserve original scemd'; exit 1; }
    log "kernel4 baseline model=$model build=$build original_scemd_sha256=${original_hash%% *}"
    NVME_SYSTEM_TEST=1 /bin/sh ./production-install.sh early || { log 'ERROR: production early stage failed'; exit 1; }
    patched_hash=$("$BB" sha256sum "$SCEMD") || exit 1
    log "kernel4 production_scemd_sha256=${patched_hash%% *}; original scemd saved under /tmp"
    apply_kernel4_guard || { log 'ERROR: kernel4 NULL guard failed'; exit 1; }
    install_raid_observer || log 'WARNING: unsupported md0 helper layout; diagnostics and wait not installed'
    exit 0
    ;;
esac
[ "$model" = synology_epyc7002_sa6400 ] && [ "$build" = 90080 ] || { log "ERROR: unsupported model/build: $model/$build"; exit 1; }
[ -f "$SCEMD" ] && [ ! -L "$SCEMD" ] || { log 'ERROR: missing or symlink scemd'; exit 1; }
links=$("$BB" stat -c %h "$SCEMD") || exit 1
[ "$links" = 1 ] || { log "ERROR: scemd has $links hard links"; exit 1; }
hash=$("$BB" sha256sum "$SCEMD") || exit 1
hash=${hash%% *}
[ "$hash" = "$ORIGINAL" ] || [ "$hash" = "$PRODUCTION" ] || [ "$hash" = "$PATCHED" ] || { log "ERROR: unrecognized scemd sha256=$hash"; exit 1; }
NVME_SYSTEM_TEST=1 /bin/sh ./production-install.sh early || { log 'ERROR: production early stage failed'; exit 1; }
hash=$("$BB" sha256sum "$SCEMD") || exit 1
hash=${hash%% *}
case " $(cat /proc/cmdline) " in
  *' nvme_observe_original=1 '*)
    [ "$hash" = "$PRODUCTION" ] || { log 'ERROR: production comparison requires the production scemd hash'; exit 1; }
    log "comparison=production scemd_sha256=$hash"
    install_raid_observer
    exit $?
    ;;
esac
[ "$hash" = "$PATCHED" ] && { log "already patched sha256=$hash"; install_raid_observer; exit $?; }
[ "$hash" = "$PRODUCTION" ] || { log "ERROR: unexpected scemd after production early stage sha256=$hash"; exit 1; }
tmp="${SCEMD}.nvmesystem-test.$$"
cp -p "$SCEMD" "$tmp" || { log 'ERROR: copy failed'; exit 1; }
printf '\105\204\355\165\016\110\213\114\044\010\343\007\073\001\351\345\116\004\000\351\220\116\004\000' | "$BB" dd of="$tmp" bs=1 seek=115368 conv=notrunc 2>/dev/null || { log 'ERROR: guard write failed'; exit 1; }
printf '\351\017\261\373\377' | "$BB" dd of="$tmp" bs=1 seek=397716 conv=notrunc 2>/dev/null || { log 'ERROR: branch write failed'; exit 1; }
hash=$("$BB" sha256sum "$tmp") || exit 1
hash=${hash%% *}
[ "$hash" = "$PATCHED" ] || { log "ERROR: patched hash mismatch $hash"; exit 1; }
mv -f "$tmp" "$SCEMD" || { log 'ERROR: activation failed'; exit 1; }
log "comparison=guarded scemd_sha256=$hash (experimental NULL guard; runtime unverified)"
install_raid_observer
