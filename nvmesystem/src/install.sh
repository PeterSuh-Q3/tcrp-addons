#!/usr/bin/env ash
#
# Copyright (C) 2022 Ing <https://github.com/wjz304>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# Copyright (C) 2024-2026 PeterSuh-Q3
#
# https://github.com/PeterSuh-Q3
#
# The additional code authored by PeterSuh-Q3 is licensed under the
# PeterSuh-Q3 Non-Commercial Source-Available License.
#
# The kernel module installed by this script is a separate component
# distributed under its applicable GPL-compatible license.
#
# From: jim3ma, https://jim.plus/blog/post/jim/synology-installation-with-nvme-disks-only
#

# PLATFORMS="epyc7002"
# PLATFORM="$(/bin/get_key_value /etc.defaults/synoinfo.conf unique | cut -d"_" -f2)"
# if ! echo "${PLATFORMS}" | grep -wq "${PLATFORM}"; then
#   echo "${PLATFORM} is not supported nvmesystem addon!"
#   exit 0
# fi
# _BUILD="$(/bin/get_key_value /etc.defaults/VERSION buildnumber)"
# if [ ${_BUILD:-42218} -lt 42218 ]; then
#   echo "${_BUILD} is not supported nvmesystem addon!"
#   exit 0
# fi

# DSM 7 receives this static applet from acovermissingbin during on_early.
# DSM 6's separate usr6.tgz instead supplies /usr/sbin/xxd.
major_version=$(sed -n 's/^majorversion="\{0,1\}\([0-9][0-9]*\)"\{0,1\}.*/\1/p' /etc.defaults/VERSION 2>/dev/null | head -n 1)
xxd_tool=
if [ "${major_version:-0}" -ge 7 ] && [ -x /usr/sbin/busybox-static ] &&
   /usr/sbin/busybox-static xxd -r -p </dev/null >/dev/null 2>&1; then
  xxd_tool=busybox
elif [ -x /usr/sbin/xxd ] && /usr/sbin/xxd -r -p </dev/null >/dev/null 2>&1; then
  xxd_tool=separate
fi
if [ -z "$xxd_tool" ] && command -v xxd >/dev/null 2>&1 && xxd -r -p </dev/null >/dev/null 2>&1; then
  xxd_tool=path
fi
if [ -z "$xxd_tool" ]; then
  echo 'nvmesystem: usable xxd unavailable; binary patch skipped' >&2
  exit 1
fi
xxd() {
  case "$xxd_tool" in
    busybox) /usr/sbin/busybox-static xxd "$@" ;;
    separate) /usr/sbin/xxd "$@" ;;
    path) command xxd "$@" ;;
  esac
}

if [ "${1}" = "early" ]; then
  echo "Installing addon nvmesystem - ${1}"
  
  # System volume is assembled with SSD Cache only, please remove SSD Cache and then reboot
  sed -i "s/support_ssd_cache=.*/support_ssd_cache=\"no\"/" /etc/synoinfo.conf /etc.defaults/synoinfo.conf

  # [CREATE][failed] Raidtool initsys
  SO_FILE="/usr/syno/bin/scemd"
  [ ! -f "${SO_FILE}.bak" ] && cp -pf "${SO_FILE}" "${SO_FILE}.bak"
  cp -f "${SO_FILE}" "${SO_FILE}.tmp"
  xxd -c "$(xxd -p "${SO_FILE}.tmp" 2>/dev/null | wc -c)" -p "${SO_FILE}.tmp" 2>/dev/null |
    sed "s/4584ed74b7488b4c24083b01/4584ed75b7488b4c24083b01/; s/4584f674b7488b4c24083b01/4584f675b7488b4c24083b01/;" | # P1: [69057,?); P2: [42218,69057);
    xxd -r -p >"${SO_FILE}" 2>/dev/null
  rm -f "${SO_FILE}.tmp"
  if [ "${NVME_SYSTEM_TEST:-0}" != 1 ] && [ -f ./stability.sh ]; then
    /bin/sh ./stability.sh || echo 'nvmesystem: stability helper failed; existing behavior retained'
  fi

elif [ "${1}" = "late" ]; then
  echo "Installing addon nvmesystem - ${1}"
  #mkdir -p "/tmpRoot/usr/rr/addons/"
  #cp -pf "${0}" "/tmpRoot/usr/rr/addons/"

  # disk/shared_disk_info_enum.c::84 Failed to allocate list in SharedDiskInfoEnum, errno=0x900.
  SO_FILE="/tmpRoot/usr/lib/libhwcontrol.so.1"
  [ ! -f "${SO_FILE}.bak" ] && cp -pf "${SO_FILE}" "${SO_FILE}.bak"
  cp -pf "${SO_FILE}" "${SO_FILE}.tmp"
  xxd -c "$(xxd -p "${SO_FILE}.tmp" 2>/dev/null | wc -c)" -p "${SO_FILE}.tmp" 2>/dev/null |
    sed "s/0f95c00fb6c0488b94240810/0f94c00fb6c0488b94240810/; s/8944240c8b44240809e84409/8944240c8b44240890904409/" | # [69057,?);     (from SA6400 69057)
    sed "s/0f95c00fb6c0488b94240810/0f94c00fb6c0488b94240810/; s/85e40f884e0100004585ed0f/85e49090909090904585ed0f/" | # [42962,69057); (from SA6400 42962)
    sed "s/0f95c00fb6c0488b4c242864/0f94c00fb6c0488b4c242864/; s/85e40f884e0100004585ed0f/85e49090909090904585ed0f/" | # [42962,69057); (from DS920+ 42962)
    sed "s/0f95c00fb6c04883c408c348/0f94c00fb6c04883c408c348/; s/85e40f88580100004585ed0f/85e49090909090904585ed0f/" | # [42218,42962); (from DS920+ 42218)
    xxd -r -p >"${SO_FILE}" 2>/dev/null
  rm -f "${SO_FILE}.tmp"

  # Create storage pool page without RAID type.
  cp -vpf ./nvmesystem.sh /tmpRoot/usr/bin/nvmesystem.sh

  [ ! -f "/tmpRoot/usr/bin/gzip" ] && cp -vpf /usr/bin/gzip /tmpRoot/usr/bin/gzip

  # systemd loads /etc/systemd/system/<unit> in preference to
  # /usr/lib/systemd/system/<unit> of the same name. This addon lived
  # in /etc/systemd/system until 2025-01-12; an old install can still
  # have a leftover copy there that permanently shadows the current
  # /usr/lib/systemd/system unit below (confirmed alongside the same
  # issue in the hdddb addon). Remove it before writing our own copy.
  if [ -f "/tmpRoot/etc/systemd/system/nvmesystem.service" ]; then
    echo "Removing stale /etc/systemd/system/nvmesystem.service override from an earlier loader"
    rm -f "/tmpRoot/etc/systemd/system/nvmesystem.service"
  fi

  mkdir -p "/tmpRoot/usr/lib/systemd/system"
  DEST="/tmpRoot/usr/lib/systemd/system/nvmesystem.service"
  {
    echo "[Unit]"
    echo "Description=RR addon nvmesystem daemon"
    echo "Wants=smpkg-custom-install.service pkgctl-StorageManager.service"
    echo "After=smpkg-custom-install.service pkgctl-StorageManager.service"
    echo
    echo "[Service]"
    echo "Type=oneshot"
    echo "RemainAfterExit=yes"
    echo "ExecStart=/bin/bash -c 'sleep 30 && /usr/bin/nvmesystem.sh > /var/log/nvmesystem_firstboot.log 2>&1'"
    echo
    echo "[Install]"
    echo "WantedBy=multi-user.target"
  } >"${DEST}"

  mkdir -vp /tmpRoot/usr/lib/systemd/system/multi-user.target.wants
  ln -vsf /usr/lib/systemd/system/nvmesystem.service /tmpRoot/usr/lib/systemd/system/multi-user.target.wants/nvmesystem.service

elif [ "${1}" = "uninstall" ]; then
  echo "Installing addon nvmesystem - ${1}"

  SO_FILE="/tmpRoot/usr/lib/libhwcontrol.so.1"
  [ -f "${SO_FILE}.bak" ] && mv -f "${SO_FILE}.bak" "${SO_FILE}"

  rm -f "/tmpRoot/usr/lib/systemd/system/multi-user.target.wants/nvmesystem.service"
  rm -f "/tmpRoot/usr/lib/systemd/system/nvmesystem.service"

  # rm -f /tmpRoot/usr/bin/gzip
  [ ! -f "/tmpRoot/usr/rr/revert.sh" ] && echo '#!/usr/bin/env bash' >/tmpRoot/usr/rr/revert.sh && chmod +x /tmpRoot/usr/rr/revert.sh
  echo "/usr/bin/nvmesystem.sh -r" >>/tmpRoot/usr/rr/revert.sh
  echo "rm -f /usr/bin/nvmesystem.sh" >>/tmpRoot/usr/rr/revert.sh
fi
