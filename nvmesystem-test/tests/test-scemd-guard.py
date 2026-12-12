#!/usr/bin/env python3
"""Run the x86-64 tool in isolated Docker against local scemd test fixtures."""
import hashlib
import json
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

tool = Path(__file__).resolve().parents[1] / "src/scemd-guard"
audit = json.loads(Path(sys.argv[1]).read_text())
collection = {Path(x["pat"]).name: x for x in json.loads(Path(sys.argv[2]).read_text())}
patterns = [bytes.fromhex(p) for p in ("4584ed74b7488b4c24083b0175bfebb1", "4584f674b7488b4c24083b0175bfebb1")]


def digest(data):
    return hashlib.sha256(data).hexdigest()


def execute(tmp, source, dest):
    return subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "--network", "none", "-v", f"{tool}:/guard:ro", "-v", f"{tmp}:/work", "--entrypoint", "/guard", "alpine:3.21", "/work/" + source, "/work/" + dest], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)


with tempfile.TemporaryDirectory(prefix="nvme-guard-tests-") as directory:
    tmp = Path(directory)
    baseline = None
    for index, item in enumerate(audit):
        record = collection[item["pat"]]
        original = Path(record["scemd"]).read_bytes()
        assert digest(original) == record["scemd_sha256"]
        found = [p for p in patterns if original.count(p) == 1]
        assert len(found) == 1
        patched = bytearray(original)
        patched[original.index(found[0]) + 3] = 0x75
        source = f"sample-{index}.in"
        output = f"sample-{index}.out"
        (tmp / source).write_bytes(patched)
        result = execute(tmp, source, output)
        assert result.returncode == 0, (item["pat"], result.stderr)
        assert digest((tmp / output).read_bytes()) == item["output_sha256"], item["pat"]
        assert (tmp / source).read_bytes() == patched
        baseline = bytes(patched)
    print(f"PASS: {len(audit)} sample results match independent analysis")

    def reject(name, data):
        source = tmp / (name + ".in")
        source.write_bytes(data)
        result = execute(tmp, source.name, name + ".out")
        assert result.returncode != 0, name
        assert not (tmp / (name + ".out")).exists(), name
        assert source.read_bytes() == data, name
        print("PASS: rejected", name)

    reject("invalid-elf", b"not ELF")
    sigs = [p[:3] + b"\x75" + p[4:] for p in patterns]
    signature = next(p for p in sigs if p in baseline)
    reject("missing-pattern", baseline.replace(signature, b"\x90" * len(signature)))
    reject("duplicate-pattern", baseline + signature)
    original_signature = signature[:3] + b"\x74" + signature[4:]
    reject("partially-patched-duplicate", baseline + original_signature)
    invalid_segment = bytearray(baseline)
    phoff = struct.unpack_from("<Q", invalid_segment, 32)[0]
    struct.pack_into("<Q", invalid_segment, phoff + 8, len(invalid_segment) + 4096)
    reject("bad-program-header", invalid_segment)
    no_cave = bytearray(baseline)
    site = baseline.index(signature)
    phoff = struct.unpack_from("<Q", baseline, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", baseline, 54)
    phdrs = [struct.unpack_from("<IIQQQQQQ", baseline, phoff + i * phentsize) for i in range(phnum)]
    code = next(p for p in phdrs if p[0] == 1 and p[1] & 1 and p[2] <= site < p[2] + p[5] and p[2] > phoff)
    no_cave[code[2]:code[2] + code[5]] = b"\x55" * code[5]
    no_cave[site:site + len(signature)] = signature
    reject("no-executable-padding", no_cave)
    altered = baseline + b"non-hash-gated-input"
    (tmp / "changed-hash.in").write_bytes(altered)
    result = execute(tmp, "changed-hash.in", "changed-hash.out")
    assert result.returncode == 0, result.stderr
    assert digest(altered) != digest(baseline)
    print("PASS: structurally identical input with different hash accepted")

    (tmp / "occupied.out").write_bytes(b"do-not-overwrite")
    result = execute(tmp, "changed-hash.in", "occupied.out")
    assert result.returncode != 0 and (tmp / "occupied.out").read_bytes() == b"do-not-overwrite"
    print("PASS: existing output not overwritten")
    os.symlink("changed-hash.in", tmp / "symlink.in")
    result = execute(tmp, "symlink.in", "symlink.out")
    assert result.returncode != 0 and not (tmp / "symlink.out").exists()
    print("PASS: symlink input rejected")
    os.link(tmp / "changed-hash.in", tmp / "hardlink.in")
    result = execute(tmp, "hardlink.in", "hardlink.out")
    assert result.returncode != 0 and not (tmp / "hardlink.out").exists()
    print("PASS: hard-linked input rejected")

print("PASS: offline tests only; no physical boot or indirect-reference proof")
