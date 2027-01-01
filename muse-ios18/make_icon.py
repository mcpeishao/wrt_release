#!/usr/bin/env python3
"""Generate a placeholder 1024x1024 AppIcon PNG (solid colour, RGB no alpha).

App icons must not contain an alpha channel; the previous RGBA (colour
type 6) PNG is rejected / dropped by actool, leaving the .app with no icon.
"""

import struct
import sys
import zlib

OUT = sys.argv[1] if len(sys.argv) > 1 else (
    "muse-ios18/MuseWeb/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
)


def chunk(tag, data):
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )


def main():
    w = h = 1024
    raw = b"".join(b"\x00" + bytes([30, 100, 200]) * w for _ in range(h))
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw))
        + chunk(b"IEND", b"")
    )
    with open(OUT, "wb") as f:
        f.write(png)
    print(f"wrote {OUT} ({len(png)} bytes)")


if __name__ == "__main__":
    main()
