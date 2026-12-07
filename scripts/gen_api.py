#!/usr/bin/env python3
# Copyright 2026 Leo Cheng
# SPDX-License-Identifier: Apache-2.0
"""Generate docs/data/api.json from moon.mod and pkg.generated.mbti files."""

import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "data" / "api.json"
DECL = re.compile(
    r"^pub(?:\([a-z]+\))?\s+(fn(?:\[[^\]]*\])?|let|suberror|struct|enum|trait|type|impl(?:\[[^\]]*\])?)\s+(.+)$"
)


def read_meta():
    mod = (ROOT / "moon.mod").read_text(encoding="utf-8")
    name = re.search(r'^name\s*=\s*"([^"]+)"', mod, re.M).group(1)
    ver = re.search(r'^version\s*=\s*"([^"]+)"', mod, re.M).group(1)
    desc_m = re.search(r'^description\s*=\s*"([^"]+)"', mod, re.M)
    return name, ver, desc_m.group(1) if desc_m else ""


def collect():
    mod_name, version, description = read_meta()
    src = ROOT / "src"
    packages = []
    for mbti in sorted(src.rglob("pkg.generated.mbti")):
        rel = mbti.parent.relative_to(src).as_posix()
        if "examples" in rel.split("/") or "internal" in rel.split("/"):
            continue
        pkg_name = mod_name if rel == "." else f"{mod_name}/{rel}"
        items = []
        for line in mbti.read_text(encoding="utf-8").splitlines():
            m = DECL.match(line.strip())
            if m:
                kind = m.group(1).split("[")[0]
                sig = m.group(2).strip()
                if "::equal(" in sig or "::not_equal(" in sig or "::to_repr(" in sig or "::output(" in sig:
                    continue
                items.append({"kind": kind, "sig": sig})
        packages.append({"name": pkg_name, "items": items})
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(
        json.dumps(
            {
                "module": mod_name,
                "version": version,
                "description": description,
                "packages": packages,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"wrote {OUT} ({len(packages)} packages)")


if __name__ == "__main__":
    collect()
