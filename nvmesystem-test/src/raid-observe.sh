#!/bin/sh
# Diagnostic wrapper: the original Synology assembler remains responsible for
# all RAID operations. A diagnostic failure must not suppress the assembler.
ORIG=/usr/syno/share/assemble_system_raid.sh.ms-observe-original
LOG=/var/log/nvme-md0-observe.log
stamp() { read -r up rest </proc/uptime; printf '%s' "$up"; }
log() { printf 'NVME-OBS t=%s %s\n' "$(stamp)" "$*" | tee -a "$LOG"; }
snapshot() {
  log "phase=$1"
  for sys in /sys/class/block/nvme*n*p1; do
    [ -e "$sys" ] || continue
    name=${sys##*/}
    dev=$(cat "$sys/dev" 2>/dev/null)
    if [ -b "/dev/$name" ]; then node=present; else node=absent; fi
    log "partition=$name sys=present dev=$node major_minor=$dev"
  done
  for dev in /dev/nvme*n*p1; do
    [ -b "$dev" ] || continue
    name=${dev##*/}
    [ -e "/sys/class/block/$name" ] || log "partition=$name sys=absent dev=present"
  done
}
candidate_snapshot() {
  # These are the same read-only discovery functions used by the assembler.
  if [ -r /usr/syno/share/get_installable_devices.sh ]; then
    (
      . /usr/syno/share/get_installable_devices.sh
      disks=$(/usr/syno/bin/synodiskport -installable_disk_list 2>/dev/null)
      candidates=$(GetSortedExistingInstallableDevices 1 2>/dev/null)
      log "installable=[$disks] md0_candidates=[$candidates]"
    ) || log 'candidate discovery failed'
  fi
}
snapshot before
candidate_snapshot
(
  # Bounded sampling; no disk writes, mounts or assembly attempts.
  i=0
  while [ "$i" -lt 30 ]; do
    snapshot sample
    sleep 0.2 || sleep 1
    i=$((i + 1))
  done
) &
observer=$!
/bin/sh "$ORIG" "$@"
result=$?
log "assembler_exit=$result"
snapshot after
candidate_snapshot
while IFS= read -r line; do log "mdstat=$line"; done </proc/mdstat
[ "$result" -ne 0 ] || kill "$observer" 2>/dev/null || :
wait "$observer" 2>/dev/null || :
log 'observation complete; successful assembly is not assumed from exit code alone'
exit "$result"
