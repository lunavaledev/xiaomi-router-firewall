#!/usr/bin/env python3
"""Build a multi-resolution Windows app_icon.ico from macOS AppIcon PNGs."""

from __future__ import annotations

import struct
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SRC_DIR = ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
OUT = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"

PREFERRED = {
    16: "app_icon_16.png",
    32: "app_icon_32.png",
    64: "app_icon_64.png",
    128: "app_icon_128.png",
    256: "app_icon_256.png",
}
SIZES = (16, 24, 32, 48, 64, 128, 256)


def load_size(size: int, master: Image.Image, base: Image.Image) -> Image.Image:
    name = PREFERRED.get(size)
    if name and (SRC_DIR / name).exists():
        img = Image.open(SRC_DIR / name).convert("RGBA")
        if img.size != (size, size):
            return img.resize((size, size), Image.Resampling.LANCZOS)
        return img
    src = master if size >= 128 else base
    return src.resize((size, size), Image.Resampling.LANCZOS)


def png_bytes(img: Image.Image) -> bytes:
    from io import BytesIO

    buf = BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def write_ico(path: Path, images: list[Image.Image]) -> None:
    """Write a true multi-size ICO with embedded PNG payloads (Vista+)."""
    entries: list[tuple[int, int, bytes]] = []
    for img in images:
        width, height = img.size
        payload = png_bytes(img)
        entries.append((width, height, payload))

    # ICONDIR + ICONDIRENTRY*n + image data
    offset = 6 + 16 * len(entries)
    parts = [struct.pack("<HHH", 0, 1, len(entries))]
    blobs: list[bytes] = []
    for width, height, payload in entries:
        # 0 means 256 in the classic ICO header fields.
        w = 0 if width >= 256 else width
        h = 0 if height >= 256 else height
        parts.append(struct.pack("<BBBBHHII", w, h, 0, 0, 1, 32, len(payload), offset))
        blobs.append(payload)
        offset += len(payload)

    path.write_bytes(b"".join(parts) + b"".join(blobs))


def main() -> None:
    base = Image.open(SRC_DIR / "app_icon_256.png").convert("RGBA")
    master = Image.open(SRC_DIR / "app_icon_1024.png").convert("RGBA")
    images = [load_size(size, master, base) for size in SIZES]
    write_ico(OUT, images)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")

    data = OUT.read_bytes()
    count = int.from_bytes(data[4:6], "little")
    print(f"entries: {count}")
    for i in range(count):
        offset = 6 + i * 16
        width = data[offset] or 256
        height = data[offset + 1] or 256
        bpp = int.from_bytes(data[offset + 6 : offset + 8], "little")
        size = int.from_bytes(data[offset + 8 : offset + 12], "little")
        print(f"  {width}x{height} bpp={bpp} bytes={size}")


if __name__ == "__main__":
    main()
