#!/usr/bin/env python3
"""README screenshot redaction helper.

Prefer the Vision OCR Swift tool for accurate public-IP + remark masks:

  swift tool/redact_screenshot_ips.swift docs/screenshots/raw.png docs/screenshots/block_list.png

Policy:
  - Hide public IPv4 addresses and table 备注 labels
  - Keep private/LAN addresses visible (10/8, 172.16/12, 192.168/16, 127/8)
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWIFT = ROOT / "tool" / "redact_screenshot_ips.swift"


def main() -> int:
    src = Path(sys.argv[1] if len(sys.argv) > 1 else "docs/screenshots/raw.png")
    dst = Path(sys.argv[2] if len(sys.argv) > 2 else "docs/screenshots/block_list.png")
    if not src.is_absolute():
        src = ROOT / src
    if not dst.is_absolute():
        dst = ROOT / dst
    if not SWIFT.exists():
        print(f"missing {SWIFT}", file=sys.stderr)
        return 1
    cmd = ["swift", str(SWIFT), str(src), str(dst)]
    print("+", " ".join(cmd))
    return subprocess.call(cmd)


if __name__ == "__main__":
    raise SystemExit(main())
