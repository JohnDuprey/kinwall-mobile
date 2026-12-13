#!/usr/bin/env python3
"""Render the unmodified kit tile at the macOS 824/1024 body grid, without shadow.
Requires rsvg-convert (librsvg) and Pillow; run: python3 mac/Brand/build-icons.py.
"""
from pathlib import Path
import subprocess
import tempfile
from PIL import Image

root = Path(__file__).resolve().parent
output = root.parent / "Agent/Assets.xcassets/AppIcon.appiconset"
with tempfile.TemporaryDirectory() as scratch:
    body = Path(scratch) / "body.png"
    subprocess.run(["rsvg-convert", "-w", "824", "-h", "824",
                    str(root / "icon-rounded-light.svg"), "-o", str(body)], check=True)
    master = Image.new("RGBA", (1024, 1024))
    master.alpha_composite(Image.open(body), (100, 100))
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = size * scale
            master.resize((pixels, pixels), Image.Resampling.LANCZOS).save(output / f"icon-{size}@{scale}x.png")
