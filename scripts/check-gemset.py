#!/usr/bin/env python3
"""Compare every sha256 in gemset.nix with the CHECKSUMS section of Gemfile.lock.

bundix computes gemset.nix from what it downloads (or finds in ~/.cache/bundix); Gemfile.lock carries the checksums that
the Discourse project committed. They must agree. Usage: check-gemset.py [--fix] <rubyEnv directory>
"""
import re
import sys
from pathlib import Path

ALPHABET = "0123456789abcdfghijklmnpqrsvwxyz"


def nix32_to_hex(value: str) -> str:
    number = 0
    for char in value:
        number = number * 32 + ALPHABET.index(char)
    return number.to_bytes(33, "big")[-32:][::-1].hex()


def hex_to_nix32(value: str) -> str:
    number = int.from_bytes(bytes.fromhex(value)[::-1], "big")
    out = ""
    for _ in range(52):
        number, rest = divmod(number, 32)
        out = ALPHABET[rest] + out
    return out


def main() -> int:
    fix = "--fix" in sys.argv
    directory = Path([a for a in sys.argv[1:] if not a.startswith("--")][0])
    lock = (directory / "Gemfile.lock").read_text()
    gemset = (directory / "gemset.nix").read_text()
    sums = dict(re.findall(r"^  (\S+ \([^)]+\)) sha256=([0-9a-f]{64})$", lock, re.M))
    checked, bad, unknown = 0, [], []
    for name, body in re.findall(r"^  \"?([A-Za-z0-9_.-]+)\"? = \{\n(.*?)^  \};", gemset, re.M | re.S):
        version = re.search(r'^    version = "([^"]+)"', body, re.M).group(1)
        sha = re.search(r'sha256 = "([0-9a-z]{52,64})"', body)
        if 'type = "gem"' not in body or not sha:
            unknown.append(f"{name} {version} (not a rubygems.org gem)")
            continue
        want = sums.get(f"{name} ({version})")
        if want is None:
            unknown.append(f"{name} {version} (no checksum in Gemfile.lock)")
            continue
        have = sha.group(1) if len(sha.group(1)) == 64 else nix32_to_hex(sha.group(1))
        assert hex_to_nix32(want) and nix32_to_hex(hex_to_nix32(want)) == want
        checked += 1
        if have != want:
            bad.append((name, version, sha.group(1), hex_to_nix32(want)))
    for name, version, old, new in bad:
        print(f"MISMATCH {name} {version}: gemset {old}, Gemfile.lock {new}")
        if fix:
            gemset = gemset.replace(old, new)
    if fix and bad:
        (directory / "gemset.nix").write_text(gemset)
    print(f"{checked} checked, {len(bad)} mismatch{' (fixed)' if fix and bad else ''}, {len(unknown)} without checksum: {', '.join(unknown) or '-'}")
    return 1 if bad and not fix else 0


sys.exit(main())
