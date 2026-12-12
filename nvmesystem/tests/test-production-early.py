#!/usr/bin/env python3
"""Exercise production early installation only inside disposable containers."""
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

addon = Path(__file__).resolve().parents[1]
audit = json.loads(Path(sys.argv[1]).read_text())
collection = {Path(x["pat"]).name: x for x in json.loads(Path(sys.argv[2]).read_text())}
share = Path(sys.argv[3])
image = sys.argv[4] if len(sys.argv) > 4 else "alpine:3.21"
cases = [
    ("DSM_SA6400_90080.pat", "normal"),
    ("DSM_DS1621xs+_90080.pat", "normal"),
    ("DSM_DS920+_42218.pat", "normal"),
    ("DSM_DS918+_42218.pat", "normal"),
    ("DSM_SA6400_90080.pat", "test-bypass"),
    ("DSM_DS920+_42218.pat", "no-pattern"),
    ("DSM_DS918+_42218.pat", "unsupported-layout"),
    ("DSM_DS920+_42218.pat", "dsm6-selector"),
]
patterns = [bytes.fromhex(p) for p in ("4584ed74b7488b4c24083b0175bfebb1", "4584f674b7488b4c24083b0175bfebb1")]
script = r'''set -eu
trap 'rc=$?; if [ "$rc" -ne 0 ] && [ -f /tmp/install-output ]; then cat /tmp/install-output >&2; fi' EXIT
mkdir -p /usr/syno/bin /usr/syno/share /etc.defaults /test-addon
mkdir -p /usr/sbin
cp /acover-busybox /usr/sbin/busybox-static
chmod 755 /usr/sbin/busybox-static
printf 'majorversion="7"\n' > /etc.defaults/VERSION
if [ "$TEST_MODE" = dsm6-selector ]; then
  printf 'majorversion="6"\n' > /etc.defaults/VERSION
  printf '#!/bin/sh\ntouch /tmp/separate-xxd-used\nexec /usr/sbin/busybox-static xxd "$@"\n' > /usr/sbin/xxd
  chmod 755 /usr/sbin/xxd
fi
cp /fixtures/scemd /usr/syno/bin/scemd
cp /fixtures/assemble_system_raid.sh /usr/syno/share/assemble_system_raid.sh
cp /fixtures/get_installable_devices.sh /usr/syno/share/get_installable_devices.sh
for f in install.sh stability.sh md0-assembler.sh md0-wait.sh busybox-static scemd-guard; do cp "/addon/src/$f" /test-addon/; done
printf 'support_ssd_cache="yes"\n' > /etc/synoinfo.conf
printf 'support_ssd_cache="yes"\n' > /etc.defaults/synoinfo.conf
cd /test-addon
if [ "$TEST_MODE" = test-bypass ]; then
  NVME_SYSTEM_TEST=1 /bin/sh ./install.sh early > /tmp/install-output 2>&1 || { cat /tmp/install-output >&2; exit 1; }
else
  /bin/sh ./install.sh early > /tmp/install-output 2>&1 || { cat /tmp/install-output >&2; exit 1; }
fi
grep -q 'support_ssd_cache="no"' /etc/synoinfo.conf
if [ "$TEST_MODE" = dsm6-selector ]; then test -f /tmp/separate-xxd-used; fi
if [ "$TEST_MODE" = test-bypass ]; then
  test ! -f /usr/syno/share/assemble_system_raid.sh.nvmesystem-original
elif [ "$TEST_MODE" = unsupported-layout ]; then
  grep -q 'unsupported disk-discovery helper' /tmp/install-output
  test ! -f /usr/syno/share/assemble_system_raid.sh.nvmesystem-original
else
  grep -q 'md0 NVMe partition stability wait enabled' /tmp/install-output
  grep -q '/exts/nvmesystem/md0-wait.sh' /usr/syno/share/get_installable_devices.sh
  test -f /usr/syno/share/assemble_system_raid.sh.nvmesystem-original
fi
if [ "$TEST_MODE" = no-pattern ]; then
  grep -q 'scemd guard did not apply' /tmp/install-output
elif [ "$TEST_MODE" != test-bypass ]; then
  grep -q 'scemd NULL guard enabled' /tmp/install-output
fi
sha256sum /usr/syno/bin/scemd
'''

with tempfile.TemporaryDirectory(prefix="nvme-prod-integration-") as temporary:
    fixture = Path(temporary)
    shutil.copyfile(share / "assemble_system_raid.sh", fixture / "assemble_system_raid.sh")
    original_helper = (share / "get_installable_devices.sh").read_bytes()
    for pat, mode in cases:
        original = Path(collection[pat]["scemd"]).read_bytes()
        pattern = next(p for p in patterns if p in original)
        if mode == "no-pattern":
            original = original.replace(pattern, b"\x90" * len(pattern))
        (fixture / "scemd").write_bytes(original)
        helper = original_helper
        if mode == "unsupported-layout":
            helper += b"\n# /usr/syno/bin/synocheckpartition duplicate for rejection test\n"
        (fixture / "get_installable_devices.sh").write_bytes(helper)
        acover = addon.parent / "acovermissingbin/auxfiles/usr/sbin/busybox-static"
        result = subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "--network", "none", "-e", f"TEST_MODE={mode}", "-v", f"{fixture}:/fixtures:ro", "-v", f"{addon}:/addon:ro", "-v", f"{acover}:/acover-busybox:ro", image, "sh", "-c", script], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)
        assert result.returncode == 0, (pat, mode, result.stdout, result.stderr)
        if mode == "test-bypass":
            expected = hashlib.sha256(original.replace(pattern, pattern[:3] + b"\x75" + pattern[4:], 1)).hexdigest()
        elif mode == "no-pattern":
            expected = hashlib.sha256(original).hexdigest()
        else:
            expected = next(x["output_sha256"] for x in audit if x["pat"] == pat)
        assert expected in result.stdout, (pat, mode, expected, result.stdout)
        assert (fixture / "scemd").read_bytes() == original
        print("PASS:", pat, mode, "guard/wait independence and scemd result", flush=True)
print("PASS: isolated production early integration; physical boot remains untested")
