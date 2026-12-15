#!/usr/bin/env python3
"""Fit the iOS artwork to the kit's rounded macOS 824/1024 body grid, without shadow.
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
    # Keep the kit tile's exact rounded outline, but use the iOS icon's artwork
    # proportions. Only the rendered tile's alpha is used; its smaller mark is ignored.
    with Image.open(body) as tile, Image.open(root.parents[1] / "assets/icon.png") as ios:
        artwork = ios.convert("RGBA").resize((824, 824), Image.Resampling.LANCZOS)
        artwork.putalpha(tile.getchannel("A"))
    master = Image.new("RGBA", (1024, 1024))
    master.alpha_composite(artwork, (100, 100))
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = size * scale
            master.resize((pixels, pixels), Image.Resampling.LANCZOS).save(output / f"icon-{size}@{scale}x.png")
