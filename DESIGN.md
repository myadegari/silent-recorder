# Silent Recorder — DESIGN.md

Design system for the Flutter UI (`flutter_app/lib/main.dart`). It follows
the Apple Human Interface Guidelines for macOS (dark appearance) and borrows
structural principles from the **Raycast**, **Linear** and **Apple**
`DESIGN.md` files in
[VoltAgent/awesome-design-md](https://github.com/VoltAgent/awesome-design-md).

## 1. Visual Theme & Atmosphere

- App icon and logo: `logo.png` (pink rounded square with a waveform).
  `flutter_app/windows/runner/resources/app_icon.ico` is generated from it
  with `python tools/make_icon.py` (cropped to its shape so it fills the
  taskbar slot). The same script writes `app_icon_rec.ico`: the logo with a
  small white dot at the top right. While recording, the runner blinks that
  icon on the taskbar button (WM_SETICON, 600 ms). Outside recording the
  plain icon is used; the window is created with it, and stop always
  restores it.
- Two appearances (dark and light) from one system. The app follows the
  Windows app theme (`ThemeMode.system`), and the window title bar follows
  it too. Both modes are calm, dense and tool-like.
- One accent: brand pink `#FF2D6E`, taken from the logo. It marks the selected source and the
  record action. Nothing else is colored.
- Depth comes from a **surface ladder + hairline borders**, never from drop
  shadows or decorative gradients.
- Persian-first, RTL layout with the Vazirmatn Soft 1.1.2 typeface.

## 2. Color Palette & Roles

Dark (default for the dark Windows theme):

| Token | Value | Role |
|---|---|---|
| `mica` | `#161617` | Window canvas (main panel) |
| `micaAlt` | `#1C1C1E` | Sidebar plane, command bar |
| `cardFill` | `#232325` | Card surface (one notch up) |
| `cardAlt` | `#2E2E31` | Elevated: picked tile, secondary button |
| `wellFill` | `#111112` | Inset wells (segmented track) |
| `strokeColor` | `rgba(255,255,255,0.10)` | Hairline borders |
| `strokeStrong` | `rgba(255,255,255,0.18)` | Hairline where it must read (picked tile) |
| `textDim` | `#A1A1A6` | Secondary text, labels |
| `textFaint` | `#6E6E73` | Disabled text, "+" between keycaps |
| `accent` | `#FF2D6E` | Selection pill, primary action, slider fill |
| `okColor` | `#30D158` | Ready state |
| `warnColor` | `#FFD60A` | Warnings |
| `errorColor` | `#FF453A` | Errors, recording state |

Light (same ladder inverted for daylight):

| Token | Light value | Role |
|---|---|---|
| `canvas` | `#F2F2F4` | Window canvas |
| `plane` | `#FAFAFB` | Sidebar plane, command bar |
| `card` | `#FFFFFF` | Card surface |
| `elevated` | `#EFEFF2` | Secondary button, disabled fill |
| `well` | `#E8E8EC` | Inset wells |
| `hairline` | `rgba(0,0,0,0.10)` | Hairline borders |
| `hairlineStrong` | `rgba(0,0,0,0.18)` | Hairline where it must read |
| `ink` | `#1C1C1E` | Primary text |
| `textDim` | `#6B6B70` | Secondary text |
| `textFaint` | `#9B9BA1` | Disabled text |
| `accent` | `#D6005A` | Selection, record (deeper so white labels stay readable) |
| `ok` | `#1B7F3B` | Ready state |
| `warn` | `#8A5A00` | Warnings |
| `error` | `#C22A22` | Errors |
| `tint` | `rgba(0,0,0,0.05)` | Hover and icon-tile fill |
| `pillFill` | `#FFFFFF` | Picked segment / tile |
| `pillText` | `#1C1C1E` | Text on a picked pill |
| `sliderTrack` | `#D8D8DE` | Inactive slider track |
| `scrollbar` | `rgba(0,0,0,0.16)` | Scrollbar thumb |

Status bars use a 12% tint of the state color, a 45% tint border and a
colored icon; the text stays default color so it remains readable in both
appearances. The accent in light mode is deeper (`#D6005A`) so white labels
on it pass contrast. The dark accent (`#FF2D6E`) is the logo stroke
(`#F20068`) lifted for the dark canvas.

## 3. Typography Rules

- Family: **Vazirmatn Soft** (400 / 500 / 600 / 700). Segoe UI and Tahoma
  are fallbacks for scripts it lacks.
- Base body size: **14** (`bodyMedium`).
- Page title: 26 / 600. Card title: 14 / 600. Sidebar title: 15 / 600.
- Field labels: 14 / 400 in `textDim`. Values: 13 with tabular figures.
- Timer: 24 / 600 with tabular figures. Captions: 12 / 400 at line-height 1.35.
- Headlines use weight **600**, not 700 (Apple/Linear "quiet headline" rule;
  Persian bold 700 looks heavier than Latin bold).
- No letter-spacing on Persian text: it can break connected letterforms.
- Every in-app string uses this family, in both languages. The Windows
  title bar and system dialogs (folder picker) are drawn by Windows in
  Segoe UI and cannot change.

## 4. Component Styling

- **Buttons**: 36px high, radius **8**, label 14 / 600.
  - Primary: accent fill, white text; press = 14% white overlay.
  - Secondary: `cardAlt` fill, hairline border, white text.
  - Ghost: text button in `textDim`.
  - Disabled: `cardFill` fill with `textFaint` text (quiet, not grayed-out loud).
- **Cards**: `cardFill`, radius **12**, 1px hairline, 20px padding.
  Heading = 24px icon tile (6% white, radius 6) + 14 / 600 label.
- **Sidebar rows**: radius **12**; selected = accent fill, white text; hover =
  white 6%. Row height stays compact (10×8 padding).
- **Audio tiles**: 2×2 grid; picked tile = `cardAlt` + `strokeStrong` +
  accent ring dot; unpicked = transparent with white 4% hover.
- **Segmented control (quality)**: `wellFill` track, radius 10, 3px inset;
  selected pill = `pillFill`, radius 7, `pillText` 600.
- **Slider**: 3px track, 8px thumb.
- **Hover**: one treatment everywhere, a 5% `tint` overlay (rows, tiles,
  segments, icon buttons).
- **Keycaps**: 22px high, `cardFill` + hairline, radius 5, 11.5 / 500.
  `Ctrl + Enter` sits left of the record button and is laid out LTR inside
  the RTL page.

## 5. Layout Principles

- Spacing scale: 4 / 8 / 10 / 12 / 16 / 20 / 24 / 32. Card gaps 16, card
  padding 20, main panel padding 32.
- Inside a card: 10 between the title and the first row, 12 between rows.
- Structure: sidebar (right, RTL first; 320px, 272px below 1000px) → main
  panel → command bar. There is no in-app title bar; the page title lives in
  the main panel.
- Main panel content is capped at 1080px and centered horizontally.
- The page header (title, source line, warning, driver progress) stays at
  the top; the card block is centered in the space that is left, so tall
  windows do not end in a large empty area.
- The cable driver notice and its actions live in the audio card only, next
  to the choice that needs the cable. No second banner in the header; a user
  who picks "Whole system" or "No audio" sees no cable warning.
- One primary button style; recording and idle share it.
- Main panel uses a card grid: two columns at ≥ 860px panel width (video +
  output in one column, audio in the other, natural heights so no card is
  stretched with empty space); one column below that.
- No modals or nested windows: everything happens on one page.

## 6. Depth & Elevation

| Level | Treatment |
|---|---|
| 0 | Canvas `mica`, no border |
| 1 | `cardFill` + hairline (cards) |
| 2 | `cardAlt` + hairline (picked tile, buttons, selected pill) |
| 3 | Active accent fill (selected source, record button) |

No drop shadows. No gradients. Focus/press feedback is a soft white overlay.

## 7. Do's and Don'ts

- Do keep exactly one accent and the same structure in both modes.
- Do follow the Windows app theme; never hard-code a mode.
- Do build hierarchy with surface notches and hairlines.
- Do keep body text at weight 400 and headings at 600.
- Do spell out state in words next to color (command bar, bars).
- Don't add shadows, glow, gradients or a second accent hue.
- Don't stretch a card to fill a row; let content define height.
- Don't add letter-spacing to Persian text.

## 8. Responsive Behavior

- Window minimum: 880 × 640.
- < 1000px window: sidebar narrows to 272px.
- < 860px main panel: card grid collapses to one column; audio tiles stay
  2×2 down to 360px card content width, then stack.
- When the cards are taller than the panel, the block starts at the top and
  scrolls; the header does not scroll.
- Controls keep a 36px minimum height; icon-only buttons are 32px with a
  tooltip label.

## 9. Language & Direction

- Two languages: Persian (default) and English.
  The choice lives in a small segmented control in the command bar and is
  saved to `%APPDATA%\SilentRecorder\settings.json`.
- Persian is RTL, English is LTR. The whole page flips: sidebar side, row
  order, text alignment. The sidebar hairline uses `BorderDirectional(end:)`
  so it always faces the main panel.
- Keycaps and shortcut hints stay LTR in both languages.
- All strings come from one table (`L10n` in `main.dart`), keyed by
  `area.name`. No literal UI text in widgets.

## 10. Agent Prompt Guide

Quick reference: canvas `#161617`, plane `#1C1C1E`, card `#232325`,
elevated `#2E2E31`, well `#111112`, hairline `rgba(255,255,255,.10)`,
text-dim `#A1A1A6`, accent `#FF2D6E`. Radii: 6 chip / 8 control / 12 card /
pill. Type: Vazirmatn Soft, body 14, titles 600.

Prompt: "Keep the existing macOS-dark design system in DESIGN.md: dark-only,
pink accent only for selection and record, hairline cards with radius 12,
no shadows or gradients, Vazirmatn Soft at weight 600 for headings, RTL
Persian labels, comfortable 8px spacing grid."
