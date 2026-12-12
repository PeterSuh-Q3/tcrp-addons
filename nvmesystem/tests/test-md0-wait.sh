#!/bin/sh
# Run only inside a disposable container with a private /sys tmpfs.
set -eu
mkdir -p /usr/syno/bin /exts/nvmesystem /sys/class/block/nvme0n1p1
cp /addon/src/busybox-static /exts/nvmesystem/busybox-static
chmod 755 /exts/nvmesystem/busybox-static
printf '#!/bin/sh\necho original-output\nexit 9\n' > /usr/syno/bin/synocheckpartition
chmod 755 /usr/syno/bin/synocheckpartition
printf '1:3\n' > /sys/class/block/nvme0n1p1/dev
mknod /dev/nvme0n1p1 b 1 3

check_result() {
  [ "$1" -eq 9 ] && [ "$(cat /tmp/md0-check-output)" = original-output ]
}
elapsed() { awk -v start="$1" -v end="$2" 'BEGIN { print end - start }'; }
read -r start rest < /proc/uptime
rc=0
/bin/sh /addon/src/md0-wait.sh nvme0n1 > /tmp/md0-check-output || rc=$?
read -r end rest < /proc/uptime
check_result "$rc"
awk -v n="$(elapsed "$start" "$end")" 'BEGIN { exit !(n < 0.2) }'
echo 'PASS: disabled path preserves stdout and status without wait'

read -r start rest < /proc/uptime
rc=0
NVME_STABILITY_WAIT=1 /bin/sh /addon/src/md0-wait.sh nvme0n1 > /tmp/md0-check-output || rc=$?
read -r end rest < /proc/uptime
check_result "$rc"
awk -v n="$(elapsed "$start" "$end")" 'BEGIN { exit !(n >= 0.18 && n < 2) }'
echo 'PASS: stable node waits approximately 0.2 seconds'

mknod /tmp/nvme-new-node b 1 4
(
  sleep 0.1
  printf '1:4\n' > /sys/class/block/nvme0n1p1/dev
  mv -f /tmp/nvme-new-node /dev/nvme0n1p1
) &
changer=$!
read -r start rest < /proc/uptime
rc=0
NVME_STABILITY_WAIT=1 /bin/sh /addon/src/md0-wait.sh nvme0n1 > /tmp/md0-check-output || rc=$?
read -r end rest < /proc/uptime
wait "$changer"
check_result "$rc"
awk -v n="$(elapsed "$start" "$end")" 'BEGIN { exit !(n >= 0.38 && n < 2) }'
echo 'PASS: changed device number restarts stability check'

mv /dev/nvme0n1p1 /tmp/nvme-saved-node
read -r start rest < /proc/uptime
rc=0
NVME_STABILITY_WAIT=1 /bin/sh /addon/src/md0-wait.sh nvme0n1 > /tmp/md0-check-output 2>/tmp/md0-check-error || rc=$?
read -r end rest < /proc/uptime
check_result "$rc"
grep -q 'did not stabilize' /tmp/md0-check-error
awk -v n="$(elapsed "$start" "$end")" 'BEGIN { exit !(n >= 4.8 && n < 8) }'
echo 'PASS: missing node times out and preserves original status'
