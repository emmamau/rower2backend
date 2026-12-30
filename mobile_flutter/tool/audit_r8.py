#!/usr/bin/env python3
"""
Audits R8 optimization metadata (r8.json) and merged ProGuard/R8 configuration
produced during Android release builds (AAB or APK).
Prints a summary to stdout, GitHub Step Summary, and a ::notice:: annotation.
"""

from __future__ import annotations

import glob
import json
import os
import re
import sys
import zipfile
from typing import Dict, List, Tuple


def _find_r8_json(root: str) -> Tuple[str, Dict]:
    # 1. Check inside release AAB first (exact metadata read by Google Play)
    for aab in sorted(glob.glob(os.path.join(root, "**", "*.aab"), recursive=True)):
        try:
            with zipfile.ZipFile(aab, "r") as zf:
                for name in zf.namelist():
                    if name.lower().endswith("r8.json"):
                        data = json.loads(zf.read(name).decode("utf-8", errors="replace"))
                        return f"{aab}!{name}", data
        except Exception:
            pass

    # 2. Fallback to intermediate r8.json / r8-metadata files produced during APK/AAB builds
    for pattern in ("**/r8.json", "**/r8_metadata*", "**/r8-metadata*"):
        for path in sorted(glob.glob(os.path.join(root, pattern), recursive=True)):
            if os.path.isfile(path):
                try:
                    raw = open(path, "r", encoding="utf-8", errors="replace").read().strip()
                    if raw.startswith("{"):
                        return path, json.loads(raw)
                except Exception:
                    pass
    return "", {}


def _audit_merged_config(config_path: str) -> Tuple[List[str], List[str], int]:
    """Returns (disabling_flags, broad_keep_rules, total_keep_rules)."""
    if not config_path or not os.path.isfile(config_path):
        return [], [], 0

    current_source = "unknown"
    disabling_flags: List[str] = []
    broad_keeps: List[str] = []
    total_keeps = 0

    section_re = re.compile(r"^#\s*The proguard configuration file for the following section is\s+(.+)$")
    disable_re = re.compile(r"^\s*-(dontoptimize|dontobfuscate|dontshrink)\b")
    broad_keep_re = re.compile(
        r"^\s*-keep(?:classeswithmembers|names)?\s+(?!.*allow(?:shrinking|obfuscation)).*\*\*.*\{\s*\*\s*;\s*\}",
        re.IGNORECASE,
    )

    with open(config_path, "r", encoding="utf-8", errors="replace") as fh:
        for raw_line in fh:
            line = raw_line.strip()
            if not line:
                continue
            m_sec = section_re.match(line)
            if m_sec:
                src = m_sec.group(1).strip()
                # Shorten gradle cache paths to readable artifact/plugin name
                parts = src.replace("\\", "/").split("/")
                current_source = "/".join(parts[-4:]) if len(parts) > 4 else src
                continue
            if line.startswith("#"):
                continue
            if line.startswith("-keep"):
                total_keeps += 1
            if disable_re.match(line):
                disabling_flags.append(f"{line}  <-- {current_source}")
            elif broad_keep_re.match(line):
                broad_keeps.append(f"{line[:120]}  <-- {current_source}")

    return disabling_flags, broad_keeps, total_keeps


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "mobile_flutter/build"
    r8_src, r8_data = _find_r8_json(root)

    cfg_candidates = sorted(
        glob.glob(os.path.join(root, "**", "r8-merged-config.txt"), recursive=True)
        + glob.glob(os.path.join("mobile_flutter", "**", "r8-merged-config.txt"), recursive=True)
    )
    cfg_path = cfg_candidates[0] if cfg_candidates else ""
    disabling, broad_keeps, total_keeps = _audit_merged_config(cfg_path)

    lines: List[str] = ["### R8 Optimization Audit"]
    notice_parts: List[str] = []

    if r8_data:
        opts = r8_data.get("options") or {}
        stats = r8_data.get("stats") or {}
        lines.append(f"- **r8.json source:** `{r8_src}`")
        lines.append(f"- **R8 version:** `{r8_data.get('version', 'unknown')}` | **DEX checksum:** `{r8_data.get('r8DexChecksumStatus', 'n/a')}`")
        lines.append(f"- **Options:** `{json.dumps(opts)}`")
        if stats:
            no_opt = stats.get("noOptimizationPercentage")
            no_obf = stats.get("noObfuscationPercentage")
            no_shr = stats.get("noShrinkingPercentage")
            eff_opt = f"{100.0 - float(no_opt):.1f}%" if isinstance(no_opt, (int, float)) else "n/a"
            eff_obf = f"{100.0 - float(no_obf):.1f}%" if isinstance(no_obf, (int, float)) else "n/a"
            eff_shr = f"{100.0 - float(no_shr):.1f}%" if isinstance(no_shr, (int, float)) else "n/a"
            lines.append(
                f"- **Play Scores:** Optimization={eff_opt} (no={no_opt}) | Shrinking={eff_shr} (no={no_shr}) | Obfuscation={eff_obf} (no={no_obf})"
            )
            notice_parts.append(
                f"r8.json: opt={eff_opt} shr={eff_shr} obf={eff_obf} opts={json.dumps(opts)}"
            )
        else:
            lines.append(f"- **Raw r8.json:** `{json.dumps(r8_data)[:600]}`")
            notice_parts.append(f"r8.json={json.dumps(r8_data)[:300]}")
    else:
        lines.append("- **r8.json:** not found in build outputs (normal for APK-only if AGP skips bundle metadata; checking merged config below)")
        notice_parts.append("r8.json=not_found")

    lines.append(f"- **Merged config:** `{cfg_path or 'not found'}` (total `-keep*` rules: {total_keeps})")
    lines.append(f"- **Disabling flags (`-dontoptimize`/`-dontobfuscate`/`-dontshrink`):** {len(disabling)}")
    for item in disabling[:20]:
        lines.append(f"  - `{item}`")
    lines.append(f"- **Broad wildcard `-keep ...** {{ *; }}` rules:** {len(broad_keeps)}")
    for item in broad_keeps[:25]:
        lines.append(f"  - `{item}`")

    notice_parts.append(f"total_keeps={total_keeps}")
    if disabling:
        notice_parts.append("DISABLING=" + " | ".join(disabling[:6]))
    else:
        notice_parts.append("DISABLING=none")
    if broad_keeps:
        notice_parts.append(f"BROAD_KEEPS({len(broad_keeps)})=" + " | ".join(broad_keeps[:8]))
    else:
        notice_parts.append("BROAD_KEEPS=0")

    report = "\n".join(lines)
    print(report)

    summary_file = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_file:
        with open(summary_file, "a", encoding="utf-8") as sf:
            sf.write("\n" + report + "\n")

    notice_msg = " ; ".join(notice_parts)
    notice_msg = notice_msg.replace("%", "%25").replace("\r", "").replace("\n", " ")
    print(f"::notice title=R8 Audit Summary::{notice_msg[:3500]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
