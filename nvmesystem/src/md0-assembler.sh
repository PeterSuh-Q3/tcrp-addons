#!/bin/sh
# Keep the original assembler responsible for RAID assembly.
NVME_STABILITY_WAIT=1
export NVME_STABILITY_WAIT
exec /bin/sh /usr/syno/share/assemble_system_raid.sh.nvmesystem-original "$@"
