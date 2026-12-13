# Kinwall Mac brand assets

Source: the Kinwall logo kit (`logo-rounds/kit` in the Kinwall Workspace), supplied by the owner.
The paths and colors are unmodified; the kit is traced from the original Kinwall drawing.

- `icon-rounded-light.svg` is copied verbatim from the kit. `build-icons.py` renders its entire
  rounded tile at 824×824 inside a transparent 1024×1024 canvas, centered with a 100px inset,
  without a shadow. The asset catalog contains the macOS 16, 32, 128, 256 and 512pt 1×/2× sizes.
- `../Agent/Assets.xcassets/KinwallMark.imageset/mark-light.svg` and `mark-dark.svg` are verbatim
  kit masters with vector preservation and an automatic dark appearance variant.
- `../Agent/Assets.xcassets/KinwallMenu.imageset/mark-mono.svg` is the verbatim mono master,
  preserved as a vector and used as an AppKit template so the menu bar supplies the ink color.

Colors: light ink `#123857`, dark ink `#E4ECF5`, heads `#4C9FE1`, tile `#EEF3F8`.
The standard native semantic colors continue to own the shield background and text.

To regenerate the app icon, install librsvg (`rsvg-convert`) and Python Pillow, then run:

```sh
python3 mac/Brand/build-icons.py
```

The kit geometry is never redrawn. The macOS-only change is the transparent outer inset.
