#!/bin/sh
# Best-effort stability improvements. Never suppress the legacy addon path.
log() { echo "nvmesystem: $*" >&2; }

install_md0_wait() {
  target=/usr/syno/share/assemble_system_raid.sh
  saved=${target}.nvmesystem-original
  helper=/usr/syno/share/get_installable_devices.sh
  helper_saved=${helper}.nvmesystem-original
  [ -f ./md0-wait.sh ] && [ -f ./md0-assembler.sh ] && [ -x ./busybox-static ] &&
    [ -f "$target" ] && [ ! -L "$target" ] && [ -f "$helper" ] && [ ! -L "$helper" ] || { log 'md0 wait prerequisites unavailable; skipped'; return 0; }
  [ ! -e "$saved" ] && [ ! -L "$saved" ] && [ ! -e "$helper_saved" ] && [ ! -L "$helper_saved" ] || { log 'md0 assembler already wrapped or backup exists; skipped'; return 0; }
  grep -q 'GetSortedExistingInstallableDevices' "$target" || { log 'unsupported md0 assembler; skipped'; return 0; }
  tmp_helper=${helper}.nvmesystem.$$
  tmp_target=${target}.nvmesystem.$$
  [ ! -e "$tmp_helper" ] && [ ! -L "$tmp_helper" ] && [ ! -e "$tmp_target" ] && [ ! -L "$tmp_target" ] || { log 'md0 temporary path already exists; skipped'; return 0; }
  cp -p "$helper" "$helper_saved" || return 1
  cp -p "$helper" "$tmp_helper" || { rm -f "$helper_saved"; return 1; }
  if ! awk '{ n += gsub("/usr/syno/bin/synocheckpartition", "/bin/sh /exts/nvmesystem/md0-wait.sh"); print } END { if (n != 1) exit 1 }' "$helper_saved" > "$tmp_helper" || ! /bin/sh -n "$tmp_helper"; then
    rm -f "$tmp_helper" "$helper_saved"
    log 'unsupported disk-discovery helper; md0 wait skipped'
    return 0
  fi
  if ! cp -p "$target" "$saved" || ! cp ./md0-assembler.sh "$tmp_target" || ! chmod 755 "$tmp_target"; then
    rm -f "$tmp_helper" "$tmp_target" "$saved" "$helper_saved"
    return 1
  fi
  if ! mv -f "$tmp_helper" "$helper"; then
    rm -f "$tmp_helper" "$tmp_target" "$saved" "$helper_saved"
    return 1
  fi
  if ! mv -f "$tmp_target" "$target"; then
    if cp -p "$helper_saved" "$helper"; then
      rm -f "$helper_saved" "$saved"
    else
      log 'WARNING: failed to restore disk-discovery helper; backups retained'
    fi
    rm -f "$tmp_target"
    return 1
  fi
  log 'md0 NVMe partition stability wait enabled'
}

apply_scemd_guard() {
  scemd=/usr/syno/bin/scemd
  [ -f "$scemd" ] && [ ! -L "$scemd" ] && [ -x ./scemd-guard ] || { log 'scemd guard prerequisites unavailable; skipped'; return 0; }
  guarded=${scemd}.nvmesystem.$$
  [ ! -e "$guarded" ] && [ ! -L "$guarded" ] || { log 'scemd temporary path already exists; guard skipped'; return 0; }
  if ! ./scemd-guard "$scemd" "$guarded"; then
    log 'scemd guard did not apply; existing scemd retained'
    return 0
  fi
  if ! mv -f "$guarded" "$scemd"; then
    rm -f "$guarded"
    log 'scemd guard activation failed; existing scemd retained'
    return 1
  fi
  log 'scemd NULL guard enabled'
}

if ! chmod 755 ./busybox-static 2>/dev/null; then
  log 'static BusyBox unavailable; md0 wait may be skipped'
fi
if ! chmod 755 ./scemd-guard 2>/dev/null; then
  log 'scemd guard executable unavailable; guard may be skipped'
fi
apply_scemd_guard || log 'scemd guard failed'
install_md0_wait || log 'md0 wait setup failed'
exit 0
