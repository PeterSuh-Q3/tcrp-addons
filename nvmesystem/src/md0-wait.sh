#!/bin/sh
# Preserve the original command's stdout and exit status.
if [ "${NVME_STABILITY_WAIT:-0}" != 1 ]; then
  exec /usr/syno/bin/synocheckpartition "$@"
fi
/usr/syno/bin/synocheckpartition "$@"
result=$?
disk=${1##*/}
case "$disk" in
  nvme*n*) ;;
  *) exit "$result" ;;
esac
partition=${disk}p1
bb=/usr/sbin/busybox-static
if [ ! -x "$bb" ]; then
  bb=/exts/nvmesystem/busybox-static
fi
if [ ! -x "$bb" ]; then
  echo 'nvmesystem: md0 wait unavailable; continuing' >&2
  exit "$result"
fi
attempts=0
stable=0
previous=
while [ "$attempts" -lt 25 ]; do
  sysdev=$(cat "/sys/class/block/$partition/dev" 2>/dev/null) || sysdev=
  ndev=
  if [ -n "$sysdev" ] && [ -b "/dev/$partition" ]; then
    hex=$("$bb" stat -c '%t:%T' "/dev/$partition" 2>/dev/null) || hex=
    case "$hex" in
      *:*) ndev=$(printf '%d:%d' "0x${hex%:*}" "0x${hex#*:}" 2>/dev/null) || ndev= ;;
    esac
  fi
  if [ -n "$ndev" ] && [ "$sysdev" = "$ndev" ]; then
    if [ "$ndev" = "$previous" ]; then stable=$((stable + 1)); else stable=1; fi
    previous=$ndev
    [ "$stable" -lt 2 ] || exit "$result"
  else
    stable=0
    previous=
  fi
  "$bb" sleep 0.2 || break
  attempts=$((attempts + 1))
done
echo "nvmesystem: $partition did not stabilize within 5 seconds; continuing" >&2
exit "$result"
