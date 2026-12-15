"""Check generated macOS icon sizing against the iOS artwork (requires Pillow)."""
from pathlib import Path
import unittest

from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[2]
ICONS = ROOT / "mac/Agent/Assets.xcassets/AppIcon.appiconset"


def ink_width(image):
    # Exclude the background and antialiased edge pixels.
    rgba = image.convert("RGBA")
    red, _, _, alpha = rgba.split()
    mask = ImageChops.multiply(red.point(lambda v: 255 if v < 80 else 0),
                               alpha.point(lambda v: 255 if v > 128 else 0))
    bounds = mask.getbbox()
    return bounds[2] - bounds[0]


def load(path):
    with Image.open(path) as image:
        return image.copy()


class AppIcons(unittest.TestCase):
    def test_logo_proportion_matches_ios(self):
        ios = load(ROOT / "assets/icon.png")
        mac = load(ICONS / "icon-512@2x.png")
        self.assertAlmostEqual(ink_width(mac) / 824, ink_width(ios) / 1024, delta=0.005)

    def test_mac_grid(self):
        master = load(ICONS / "icon-512@2x.png")
        self.assertEqual(master.getchannel("A").getbbox(), (100, 100, 924, 924))
        self.assertEqual(master.getpixel((100, 100))[3], 0)
        self.assertEqual(master.getpixel((512, 100))[3], 255)

    def test_catalog_sizes(self):
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                with self.subTest(size=size, scale=scale):
                    icon = load(ICONS / f"icon-{size}@{scale}x.png")
                    self.assertEqual(icon.size, (size * scale, size * scale))
                    self.assertEqual(icon.mode, "RGBA")


if __name__ == "__main__":
    unittest.main()
