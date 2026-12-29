# Importer icon (Icon Composer)

`../../RetroLiveImporter/AppIcon.icon` is the Icon Composer document (Xcode 27). Open it directly in Icon Composer, or run `ictool` on it. `preview-1024.png` and `preview-60.png` are exports of its Default appearance.

Each SVG in this folder is a full 1024 x 1024 transparent layer, ordered back to front:

1. `01-background.svg` — full-bleed radial gradient (#27292C to #1C1E21).
2. `02-aperture-ring.svg` — six filled aperture segments (outer radius 364, inner radius 248, gap 40 at centerline, gaps centered on 12/2/4/6/8/10 o'clock).
3. `03-photo-card.svg` — 380 x 286 card at (322, 369), corner radius 34. Single outline path: the mountain notch is open to the bottom edge and the sun is a counter-wound circle hole. Do not go back to an even-odd cutout: overlapping the corner arcs produces hook artifacts at the card's bottom corners in Icon Composer.
4. `04-amber-dot.svg` — amber status dot, center (860, 160), radius 48.

## Settings inside AppIcon.icon

- Document background fill: solid #1E2023. The default automatic azure gradient bleeds blue into the bottom of the card in Default appearance.
- `02-aperture-ring` and `03-photo-card`: Fill stays Automatic; Dark appearance has a Solid white override because Automatic renders the warm white as system Azure in Dark.
- Group: Liquid Glass defaults (Individual, Specular automatic, Translucency 30%, neutral Shadow 50%, blur and refraction off).

Keep glass effects in Icon Composer, not in the SVGs.

## Export

    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" ../../RetroLiveImporter/AppIcon.icon \
      --export-image --output-file out.png --platform iOS --rendition Default \
      --width 1024 --height 1024 --scale 1

`--rendition` accepts Default, Dark, Mono, TintedDark; add `--design-generation 26` to preview the older rendering.
## Xcode integration

`../../RetroLiveImporter/AppIcon.icon` is a target resource of `RetroLiveImporter`
(not an asset-catalog member). The target's App Icon name is `AppIcon`, matching
the document name; the old `AppIcon.appiconset` was removed so Xcode compiles
this document as the only app icon source. With an iOS 17 deployment target,
Xcode also generates the flat legacy icon sizes for pre-Liquid Glass systems at
build time.
