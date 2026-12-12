#!/usr/bin/env python3
"""Emulate generated branch trampolines; never execute the Synology program."""
import json
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from unicorn import Uc, UC_ARCH_X86, UC_HOOK_CODE, UC_MODE_64
from unicorn.x86_const import UC_X86_REG_EFLAGS, UC_X86_REG_R13, UC_X86_REG_R14, UC_X86_REG_RAX, UC_X86_REG_RIP, UC_X86_REG_RSP

tool = Path(__file__).resolve().parents[1] / "src/scemd-guard"
audit = json.loads(Path(sys.argv[1]).read_text())
collection = {Path(x["pat"]).name: x for x in json.loads(Path(sys.argv[2]).read_text())}
patterns = [bytes.fromhex(p) for p in ("4584ed74b7488b4c24083b0175bfebb1", "4584f674b7488b4c24083b0175bfebb1")]
cases = [(1, None, 7, None), (0, None, 7, None), (1, 10, 10, None), (0, 10, 10, True), (0, 10, 3, False), (0, 3, 10, False), (0, 1, 0x80000000, False), (0, 0xffffffff, 0x7fffffff, False)]


def emulate(data, row, flag, pointer_value, eax, expect_equal):
    site = int(row["site_offset"], 16)
    phoff = struct.unpack_from("<Q", data, 32)[0]
    phentsize, phnum = struct.unpack_from("<HH", data, 54)
    segments = [struct.unpack_from("<IIQQQQQQ", data, phoff+i*phentsize) for i in range(phnum)]
    segment = next(p for p in segments if p[0] == 1 and p[1] & 1 and p[2] <= site < p[2]+p[5])
    _, _, offset, vaddr, _, size, memsize, _ = segment
    site_addr = vaddr + site - offset
    low = vaddr & ~0xfff
    high = (vaddr + max(size, memsize) + 0xfff) & ~0xfff
    uc = Uc(UC_ARCH_X86, UC_MODE_64)
    uc.mem_map(low, high-low)
    uc.mem_write(vaddr, data[offset:offset+size])
    stack, value = 0x10000000, 0x11000000
    uc.mem_map(stack, 0x10000)
    uc.mem_map(value, 0x1000)
    rsp = stack + 0x8000
    ptr = 0 if pointer_value is None else value
    uc.mem_write(rsp+8, struct.pack("<Q", ptr))
    if ptr:
        uc.mem_write(ptr, struct.pack("<I", pointer_value))
    uc.reg_write(UC_X86_REG_RSP, rsp)
    uc.reg_write(UC_X86_REG_RAX, eax)
    flag_reg = UC_X86_REG_R13 if row["flag_register"] == "r13b" else UC_X86_REG_R14
    uc.reg_write(flag_reg, flag)
    destinations = {site_addr-0x44: "exclude", site_addr+12: "compare"}
    observed = []
    def stop_at_destination(machine, address, size, user):
        if address in destinations:
            observed.append(destinations[address])
            machine.emu_stop()
    uc.hook_add(UC_HOOK_CODE, stop_at_destination)
    uc.emu_start(site_addr, 0, count=20)
    expected = "exclude" if flag or pointer_value is None else "compare"
    assert observed == [expected], (row["pat"], flag, pointer_value, observed)
    assert uc.reg_read(UC_X86_REG_RSP) == rsp
    assert uc.reg_read(UC_X86_REG_RAX) == eax
    if expect_equal is not None:
        flags = uc.reg_read(UC_X86_REG_EFLAGS)
        zf = bool(flags & (1 << 6))
        assert zf == expect_equal, (row["pat"], eax, pointer_value, zf)
        difference = (eax - pointer_value) & 0xffffffff
        assert bool(flags & 1) == (eax < pointer_value)
        assert bool(flags & (1 << 7)) == bool(difference & 0x80000000)
        assert bool(flags & (1 << 11)) == bool((eax ^ pointer_value) & (eax ^ difference) & 0x80000000)


with tempfile.TemporaryDirectory(prefix="nvme-guard-flow-") as temporary:
    tmp = Path(temporary)
    for index, row in enumerate(audit):
        original = Path(collection[row["pat"]]["scemd"]).read_bytes()
        pattern = next(p for p in patterns if original.count(p) == 1)
        production = original.replace(pattern, pattern[:3] + b"\x75" + pattern[4:], 1)
        (tmp / "input").write_bytes(production)
        result = subprocess.run(["docker", "run", "--rm", "--platform", "linux/amd64", "--network", "none", "-v", f"{tool}:/guard:ro", "-v", f"{tmp}:/work", "--entrypoint", "/guard", "alpine:3.21", "/work/input", "/work/output"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)
        assert result.returncode == 0, (row["pat"], result.stderr)
        guarded = (tmp / "output").read_bytes()
        for values in cases:
            emulate(guarded, row, *values)
        (tmp / "output").unlink()
        print("PASS:", row["pat"], "eight emulated NULL/flag/comparison cases", flush=True)
print("PASS: generated trampoline control flow only; not a DSM boot or indirect-reference proof")
