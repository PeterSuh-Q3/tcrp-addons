#!/bin/sh
# Diagnostic wrapper: the original Synology assembler remains responsible for
# all RAID operations. A diagnostic failure must not suppress the assembler.
ORIG=/usr/syno/share/assemble_system_raid.sh.ms-observe-original
LOG=/var/log/nvme-md0-observe.log
BB=/exts/nvmesystem-test/busybox-static
stamp() { read -r up rest </proc/uptime; printf '%s' "$up"; }
log() { printf 'NVME-OBS t=%s %s\n' "$(stamp)" "$*" | tee -a "$LOG"; }
snapshot() {
  log "phase=$1"
  for sys in /sys/class/block/nvme*n*p1; do
    [ -e "$sys" ] || continue
    name=${sys##*/}
    dev=$(cat "$sys/dev" 2>/dev/null)
    node=absent
    node_number=unknown
    match=unknown
    if [ -b "/dev/$name" ]; then
      node=present
      node_hex=$("$BB" stat -c '%t:%T' "/dev/$name" 2>/dev/null) || node_hex=
      case "$node_hex" in
        *:*)
          major_hex=${node_hex%:*}; minor_hex=${node_hex#*:}
          node_number=$(printf '%d:%d' "0x$major_hex" "0x$minor_hex" 2>/dev/null) || node_number=unknown
          if [ "$dev" = "$node_number" ]; then match=yes; else match=no; fi
          ;;
      esac
    fi
    log "partition=$name sys=present sys_dev=$dev dev=$node node_dev=$node_number match=$match"
  done
  for dev in /dev/nvme*n*p1; do
    [ -b "$dev" ] || continue
    name=${dev##*/}
    [ -e "/sys/class/block/$name" ] || log "partition=$name sys=absent dev=present"
  done
}
candidate_snapshot() {
  # Only after the assembler: the discovery commands can trigger a rescan.
  if [ -r /usr/syno/share/get_installable_devices.sh ]; then
    log 'post_assembly_candidate_probe=start'
    snapshot probe_before
    candidates=$("$BB" timeout 3 /bin/sh -c '. /usr/syno/share/get_installable_devices.sh; GetSortedExistingInstallableDevices 1' 2>/dev/null)
    probe_rc=$?
    log "post_assembly_candidate_probe=end rc=$probe_rc md0_candidates=[$candidates]"
    snapshot probe_after
  fi
}
[ -x "$BB" ] || { echo 'NVME-OBS: static BusyBox unavailable; invoking original assembler without diagnostics'; exec /bin/sh "$ORIG" "$@"; }
snapshot before
(
  # Bounded sampling; no disk writes, mounts or assembly attempts.
  i=0
  read -r start rest </proc/uptime
  start=${start%%.*}
  while [ "$i" -lt 30 ]; do
    snapshot sample
    read -r now rest </proc/uptime
    now=${now%%.*}
    [ $((now - start)) -lt 6 ] || break
    "$BB" sleep 0.2 || break
    i=$((i + 1))
  done
) &
observer=$!
/bin/sh "$ORIG" "$@"
result=$?
log "assembler_exit=$result"
snapshot after
while IFS= read -r line; do log "mdstat=$line"; done </proc/mdstat
[ "$result" -ne 0 ] || kill "$observer" 2>/dev/null || :
wait "$observer" 2>/dev/null || :
[ "$result" -eq 0 ] || candidate_snapshot
log 'observation complete; successful assembly is not assumed from exit code alone'
exit "$result"
