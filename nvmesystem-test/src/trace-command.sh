#!/bin/sh
# Only the observer-enabled assembler receives NVME_OBS_TRACE=1. stdout and
# the exit status belong to the original command and are never intercepted.
which_command=$1
shift
case "$which_command" in
  synodiskport) program=/usr/syno/bin/synodiskport ;;
  synocheckpartition) program=/usr/syno/bin/synocheckpartition ;;
  *) exit 127 ;;
esac
[ "${NVME_OBS_TRACE:-0}" = 1 ] || exec "$program" "$@"
BB=/exts/nvmesystem-test/busybox-static
LOG=/var/log/nvme-md0-observe.log
emit() {
  read -r up rest </proc/uptime
  line="NVME-CALL t=$up pid=$$ $*"
  printf '%s\n' "$line" >>"$LOG" 2>/dev/null || :
  printf '%s\n' "$line" >/dev/console 2>/dev/null || :
}
observe() {
  phase=$1
  for path in /sys/class/block/nvme*n*p1; do
    [ -e "$path" ] || continue
    name=${path##*/}
    sysdev=$(cat "$path/dev" 2>/dev/null) || sysdev=unknown
    dev=absent; ndev=unknown; match=unknown
    if [ -b "/dev/$name" ]; then
      dev=present
      hex=$("$BB" stat -c '%t:%T' "/dev/$name" 2>/dev/null) || hex=
      case "$hex" in
        *:*) ndev=$(printf '%d:%d' "0x${hex%:*}" "0x${hex#*:}" 2>/dev/null) || ndev=unknown
             [ "$sysdev" = "$ndev" ] && match=yes || match=no ;;
      esac
    fi
    emit "phase=$phase command=$which_command partition=$name sys_dev=$sysdev dev=$dev node_dev=$ndev match=$match"
  done
}
emit "phase=start command=$which_command args=[$*]"
observe before
"$program" "$@"
result=$?
observe after
emit "phase=end command=$which_command args=[$*] rc=$result"
exit "$result"
