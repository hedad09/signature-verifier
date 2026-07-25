#!/usr/bin/env python3
"""Emit a JSON manifest of the public surface of SignatureVerifier.sol."""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTRACT = ROOT / "src" / "SignatureVerifier.sol"
SCHEMA = ROOT / "payload.schema.json"

FUNCTION = re.compile(
    r"^\s*function\s+(\w+)\s*\(([^)]*)\)\s*([^;{]*)[{;]",
    re.MULTILINE,
)

VISIBILITY = {"public", "external", "internal", "private"}
MUTABILITY = {"view", "pure", "payable"}


def parse_functions(source):
    entries = []
    for name, args, tail in FUNCTION.findall(source):
        words = tail.split()
        visibility = next((w for w in words if w in VISIBILITY), "internal")
        mutability = next((w for w in words if w in MUTABILITY), "nonpayable")
        params = [part.strip() for part in args.split(",") if part.strip()]
        entries.append(
            {
                "name": name,
                "visibility": visibility,
                "mutability": mutability,
                "params": params,
            }
        )
    return entries


def main(argv):
    source = CONTRACT.read_text(encoding="utf-8")
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    manifest = {
        "contract": "SignatureVerifier",
        "payloadSchema": schema["title"],
        "functions": parse_functions(source),
    }
    json.dump(manifest, sys.stdout, indent=2, sort_keys=True)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
