#!/bin/sh
# Run only inside a disposable container with a private /sys tmpfs.
set -eu
mkdir -p /usr/syno/bin /usr/syno/share /exts/nvmesystem /sys/class/block/nvme0n1p1 /test-addon
cp /addon/src/stability.sh /addon/src/md0-assembler.sh /addon/src/md0-wait.sh /addon/src/busybox-static /test-addon/
cp /addon/src/md0-wait.sh /addon/src/busybox-static /exts/nvmesystem/
chmod 755 /exts/nvmesystem/busybox-static
printf '#!/bin/sh\necho checker-output\nexit 9\n' > /usr/syno/bin/synocheckpartition
chmod 755 /usr/syno/bin/synocheckpartition
printf '#!/bin/sh\n. /usr/syno/share/get_installable_devices.sh\nGetSortedExistingInstallableDevices\n' > /usr/syno/share/assemble_system_raid.sh
printf '#!/bin/sh\nGetSortedExistingInstallableDevices() { /usr/syno/bin/synocheckpartition nvme0n1; }\n' > /usr/syno/share/get_installable_devices.sh
printf '1:3\n' > /sys/class/block/nvme0n1p1/dev
mknod /dev/nvme0n1p1 b 1 3
cd /test-addon
/bin/sh ./stability.sh > /tmp/nvme-stability-test.log 2>&1
grep -q 'scemd guard prerequisites unavailable' /tmp/nvme-stability-test.log
grep -q 'md0 NVMe partition stability wait enabled' /tmp/nvme-stability-test.log
test -f /usr/syno/share/assemble_system_raid.sh.nvmesystem-original
test -f /usr/syno/share/get_installable_devices.sh.nvmesystem-original

read -r start rest < /proc/uptime
rc=0
/bin/sh /usr/syno/share/assemble_system_raid.sh > /tmp/assembler-output || rc=$?
read -r end rest < /proc/uptime
[ "$rc" -eq 9 ] && [ "$(cat /tmp/assembler-output)" = checker-output ]
awk -v start="$start" -v end="$end" 'BEGIN { d = end - start; exit !(d >= 0.18 && d < 2) }'
echo 'PASS: wrapped assembler propagates wait and preserves stdout/status'

read -r start rest < /proc/uptime
rc=0
/bin/sh -c '. /usr/syno/share/get_installable_devices.sh; GetSortedExistingInstallableDevices' > /tmp/assembler-output || rc=$?
read -r end rest < /proc/uptime
[ "$rc" -eq 9 ] && [ "$(cat /tmp/assembler-output)" = checker-output ]
awk -v start="$start" -v end="$end" 'BEGIN { exit !((end - start) < 0.2) }'
echo 'PASS: calls outside assembler bypass the wait'
