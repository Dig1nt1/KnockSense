# KnockSense — Logo Guidelines

![KnockSense](png/knocksense-horizontal-color.png)

## 1. The logo
- **Idea:** a K whose leg is two knocks. The ● ● pattern you knock on your Mac is built into the letter. It reads
  as a K first, then as "knock knock".
- **Versions:** horizontal (primary) · stacked · symbol only · wordmark only · small-size symbol (16–24 px).
- **Colour schemes:** `color` (ink K, blue knocks, for light backgrounds) · `reversed` (white K, light-blue knocks, for
  dark backgrounds) · `black` · `white` · `blue` (one colour).
- **Files:**
  - `logo/*.svg`: masters. Use these whenever you can; they scale to any size.
  - `png/*.png`: transparent PNGs.
  - `app-icon/`: macOS app icon (SVG and 1024 px PNG).
  - `web/`: favicon.svg/.ico, touch and PWA icons.
  - `social/og.png`: link preview image, 1200 × 630.
  - `board/`: presentation slides with mockups.

## 2. Construction
- 256-unit grid. Stem 40 wide with round ends, from y 32 to y 224. The arm is exactly 45° and the same width.
- The two knocks have radius 23, sit on a 45° line and have equal 10-unit gaps (dot to stem, dot to arm, dot to dot).
  They overshoot the baseline by 2 units so they look the same height as the stem.
- **Small-size cut** (`knocksense-symbol-small.svg`): stem 48, knocks 26, gaps 13. Use it at **24 px and below**:
  menu bar, favicons, list icons. The menu bar icon in the app is drawn from this geometry (`KnockMark.swift`).

## 3. Clear space
Keep a clear zone of **one knock** (the diameter of a dot) on every side. In the horizontal lockup, the gap between the
symbol and the wordmark is fixed at 1.4 × the stem width. Never change it.

## 4. Minimum size
| Version | Screen | Print |
|---|---|---|
| Horizontal | 96 px wide | 25 mm wide |
| Stacked | 64 px wide | 18 mm wide |
| Symbol | 24 px (16 px with the small cut) | 6 mm |

## 5. Colour
| Name | HEX | RGB | CMYK (approx.) | Pantone (nearest, check against a swatch) |
|---|---|---|---|---|
| Ink | `#0E1116` | 14 17 22 | 70 60 50 90 | Black 6 C |
| Knock Blue | `#1F6FEB` | 31 111 235 | 85 55 0 0 | 2727 C |
| Knock Blue (on dark) | `#4C8DFF` | 76 141 255 | 70 40 0 0 | 2727 C (tint) |
| White | `#FFFFFF` | 255 255 255 | 0 0 0 0 | — |

**Rule of thumb:** blue is only for knocks. In the logo it's the two dots; in the product and on the website it marks the
moment a knock is heard. Keep everything else ink, white or grey.

**Approved pairs:** colour on white or light grey · reversed on Ink · white on Knock Blue · black on white.
On photos, use the white or black version over a calm area.

## 6. Typography
- **Wordmark:** Inter Display SemiBold, tracking −1.5 %, converted to outlines. Never retype it.
- **Website:** Geist (UI) and Geist Mono (cells). **App:** the system font (SF Pro).
- **Licences:** Inter and Geist are under the SIL Open Font License, which allows logo use.

## 7. Don'ts
Don't:
- stretch, squash or rotate the logo;
- recolour the dots in anything but Knock Blue, or the K in blue while the dots stay blue;
- add shadows, outlines, gradients or glows, except in the app icon artwork, which already contains its own;
- move, resize or add knocks. There are always exactly two.
- rearrange the lockup or change the symbol-to-wordmark gap;
- place it on busy backgrounds without a solid tile behind it;
- use the regular symbol below 24 px; use the small cut instead.

## 8. Notes
- **Trademark:** no search has been done. Run one before any wider launch: national trademark databases plus a reverse
  image search.
- **Process:** built with the logo-design skill (brief → 8 one-liners → 3 concepts → this direction), audited at
  100/100 with `svg_audit.py`, and checked at 16/32/64 px, in one colour, reversed and blurred.
- **Regenerating:** the scripts in `src/` rebuild the PNGs and slides (`node src/render.js`, `node src/shots.js`,
  `node src/og.js`).
