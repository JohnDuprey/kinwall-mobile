# Kinwall Mac brand assets

Source: the Kinwall logo kit (`logo-rounds/kit` in the Kinwall Workspace), supplied by the owner.
The paths and colors are unmodified; the kit is traced from the original Kinwall drawing.

- `icon-rounded-light.svg` is copied verbatim from the kit. `build-icons.py` uses its rounded
  outline as an alpha mask for the iOS artwork in `../../assets/icon.png`, scaled to 824×824.
  This preserves the iOS logo's geometry, colors and proportions (the braces span about 87% of
  the tile width), inside a transparent 1024×1024 canvas centered with a 100px inset and no
  shadow. The asset catalog contains the macOS 16, 32, 128, 256 and 512pt 1×/2× sizes.
- `../Agent/Assets.xcassets/KinwallMark.imageset/mark-light.svg` and `mark-dark.svg` are verbatim
  kit masters with vector preservation and an automatic dark appearance variant.
- `../Agent/Assets.xcassets/KinwallMenu.imageset/mark-mono.svg` is the verbatim mono master,
  preserved as a vector and used as an AppKit template so the menu bar supplies the ink color.

Colors: light ink `#123857`, dark ink `#E4ECF5`, heads `#4C9FE1`, tile `#EEF3F8`.
The standard native semantic colors continue to own the shield background and text.

To regenerate the app icon, install librsvg (`rsvg-convert`) and Python Pillow, then run:

```sh
python3 mac/Brand/build-icons.py
python3 mac/Brand/test_icons.py
```

The kit geometry is never redrawn. The macOS adaptation is the rounded mask and transparent
outer inset; the artwork inside the tile matches the iOS app. The checks cover logo proportions,
the macOS body grid and every catalog size. Check the generated 16pt and 32pt images visually
after regeneration, including their 2× variants.

The package builds the app's asset catalog directly (`../package.sh`); it has no separate
installer icon or background artwork to update. Most README screenshots show the shield,
settings and menu-bar mark. `../Screenshots/uninstall/confirm.png` embeds the app icon as the
critical alert's badge and needs recapturing whenever the app icon changes.
