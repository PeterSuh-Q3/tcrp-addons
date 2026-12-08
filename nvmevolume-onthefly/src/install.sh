#!/usr/bin/env ash

#
# Copyright (C) 2024-2026 PeterSuh-Q3
# https://github.com/PeterSuh-Q3
#
# This installer script is licensed under the
# PeterSuh-Q3 Non-Commercial Source-Available License.
#
# The kernel module installed by this script is a separate component
# distributed under its applicable GPL-compatible license.
#
for addon in nvmesystem nvmesystem-test; do
  if [ -d "/exts/${addon}" ]; then
    echo "nvmevolume-onthefly: ${addon} is present; skipping duplicate library patch."
    exit 0
  fi
done

# | status      | Hexa value                    |
# | original    | 803e 00b8 0100 0000 7520 488b | 7.1.X
# | original    | 803e 00b8 0100 0000 7524 488b | 7.2.X
# | patched     | 803e 00b8 0100 0000 9090 488b |

PLATFORM="$(uname -a | awk '{print $NF}' | cut -d '_' -f2)"
tmpRoot="/tmpRoot"
file="/lib64/libhwcontrol.so.1"

KVER_CLEAN=$(uname -r | sed -n 's/^\([0-9]\+\.[0-9]\+\.[0-9]\+\).*/\1/p')
ZPADKVER=$(printf "%01d%03d%03d\n" $(echo "$KVER_CLEAN" | tr '.' ' '))

if [ "${1}" = "late" ]; then
  echo "nvmevolume-onthefly - ${1}"
  if [ "${PLATFORM}" = "broadwellnk" ]; then
    echo "nvmevolume-onthefly - ${1}, Skip ${PLATFORM} (Not Supported)"
    exit 0
  fi

  if [ "$ZPADKVER" -le 4004059 ]; then
    echo "(Not Supported) nvmevolume-onthefly - ${1}, It does not work on kernel versions 4.4.59 and earlier." 
    exit 0
  fi  
    
  [ ! -f "${tmpRoot}${file}.bak" ] && cp -vf "${tmpRoot}${file}" "${tmpRoot}${file}.bak"
  ${tmpRoot}/usr/bin/xxd -c $(${tmpRoot}/usr/bin/xxd -p "${tmpRoot}${file}.bak" | wc -c) -p "${tmpRoot}${file}.bak" | sed "s/803e00b801000000752.488b/803e00b8010000009090488b/" | ${tmpRoot}/usr/bin/xxd -r -p > "${tmpRoot}${file}"
fi
