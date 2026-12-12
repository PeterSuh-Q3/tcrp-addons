#!/usr/bin/env python3
"""Exercise the actual early installer in disposable, networkless containers."""
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parents[2]
addon = repo / "nvmesystem-test/src"
audit = json.loads(Path(sys.argv[1]).read_text())
collection = {Path(x["pat"]).name: x for x in json.loads(Path(sys.argv[2]).read_text())}
source_scripts = Path(sys.argv[3])
models = [
    ("DSM_SA6400_90080.pat", "synology_epyc7002_sa6400", "guarded"),
    ("DSM_DS1621xs+_90080.pat", "synology_broadwellnk_3622xs+", "guarded"),
    ("DSM_DS920+_42218.pat", "synology_geminilake_920+", "guarded"),
    ("DSM_DS918+_42218.pat", "synology_apollolake_918+", "guarded"),
    ("DSM_SA6400_90080.pat", "synology_epyc7002_sa6400", "production"),
    ("DSM_DS920+_42218.pat", "synology_geminilake_920+", "reject"),
]

expected_production = next(x["sha256"] for x in json.loads((repo / "nvmesystem-test/recipes/universal.json").read_text())["files"] if x["name"] == "production-install.sh")
# While preparing a paired production/test change, the matching source can be
# in the worktree; otherwise use the committed production source.
production = (repo / "nvmesystem/src/install.sh").read_bytes()
if hashlib.sha256(production).hexdigest() != expected_production:
    production = subprocess.check_output(["git", "show", "HEAD:nvmesystem/src/install.sh"], cwd=repo)
assert hashlib.sha256(production).hexdigest() == expected_production

container_script = r'''set -eu
mkdir -p /usr/syno/bin /usr/syno/share /etc.defaults /test-addon
mkdir -p /usr/sbin
cp /acover-busybox /usr/sbin/busybox-static
chmod 755 /usr/sbin/busybox-static
printf 'majorversion="7"\n' > /etc.defaults/VERSION
cp /fixtures/scemd /usr/syno/bin/scemd
cp /fixtures/assemble_system_raid.sh /usr/syno/share/assemble_system_raid.sh
cp /fixtures/get_installable_devices.sh /usr/syno/share/get_installable_devices.sh
cp /fixtures/production-install.sh /test-addon/production-install.sh
cp /addon/install.sh /addon/raid-observe.sh /addon/trace-command.sh /addon/busybox-static /addon/scemd-guard /test-addon/
printf '#!/bin/sh\ncase "$2" in unique) echo "$TEST_MODEL";; buildnumber) echo "$TEST_BUILD";; esac\n' > /bin/get_key_value
chmod 755 /bin/get_key_value
printf 'support_ssd_cache="yes"\n' > /etc/synoinfo.conf
printf 'support_ssd_cache="yes"\n' > /etc.defaults/synoinfo.conf
if [ "$TEST_MODE" = production ]; then
  mkdir /mock
  printf '#!/bin/sh\nif [ "$1" = /proc/cmdline ]; then echo nvme_observe_original=1; else exec /bin/cat "$@"; fi\n' > /mock/cat
  chmod 755 /mock/cat
  PATH=/mock:$PATH; export PATH
fi
cd /test-addon
if [ "$TEST_MODE" = reject ]; then
  if /bin/sh ./install.sh early; then echo 'unexpected success'; exit 1; fi
  grep -q 'production scemd retained' /tmp/nvmesystem-test.log
  sha256sum /usr/syno/bin/scemd
  exit 0
fi
/bin/sh ./install.sh early
grep -q 'support_ssd_cache="no"' /etc/synoinfo.conf
grep -q "comparison=$TEST_MODE" /tmp/nvmesystem-test.log
grep -q '/exts/nvmesystem-test/trace-command.sh synocheckpartition' /usr/syno/share/get_installable_devices.sh
test -f /usr/syno/share/assemble_system_raid.sh.ms-observe-original
sha256sum /usr/syno/bin/scemd
'''

with tempfile.TemporaryDirectory(prefix="nvme-early-integration-") as temporary:
    fixture = Path(temporary)
    (fixture / "production-install.sh").write_bytes(production)
    for name in ("assemble_system_raid.sh", "get_installable_devices.sh"):
        shutil.copyfile(source_scripts / name, fixture / name)
    for pat, model, mode in models:
        original = Path(collection[pat]["scemd"]).read_bytes()
        patterns = [bytes.fromhex(p) for p in ("4584ed74b7488b4c24083b0175bfebb1", "4584f674b7488b4c24083b0175bfebb1")]
        pattern = next(p for p in patterns if p in original)
        if mode == "reject":
            original = original.replace(pattern, b"\x90" * len(pattern))
        (fixture / "scemd").write_bytes(original)
        build = Path(pat).stem.rsplit("_", 1)[1]
        acover = repo / "acovermissingbin/auxfiles/usr/sbin/busybox-static"
        result = subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "--network", "none", "-e", f"TEST_MODEL={model}", "-e", f"TEST_MODE={mode}", "-e", f"TEST_BUILD={build}", "-v", f"{fixture}:/fixtures:ro", "-v", f"{addon}:/addon:ro", "-v", f"{acover}:/acover-busybox:ro", "alpine:3.21", "sh", "-c", container_script], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)
        assert result.returncode == 0, (pat, result.stdout, result.stderr)
        if mode == "guarded":
            expected = next(x["output_sha256"] for x in audit if x["pat"] == pat)
        elif mode == "production":
            expected = hashlib.sha256(original.replace(pattern, pattern[:3] + b"\x75" + pattern[4:], 1)).hexdigest()
        else:
            expected = hashlib.sha256(original).hexdigest()
        assert expected in result.stdout, (pat, expected, result.stdout)
        assert (fixture / "scemd").read_bytes() == original
        print("PASS:", pat, mode, "early handler and resulting scemd", flush=True)
print("PASS: disposable container integration; no physical boot or indirect-reference proof")
