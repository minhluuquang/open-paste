---
version: "alpha"
name: "OpenPaste"
description: "Open source clipboard manager for macOS and iOS following Apple HIG"
colors:
  accent: "{colors.systemAccent}"
  systemAccent: "controlAccentColor"
  labelPrimary: "labelColor"
  labelSecondary: "secondaryLabelColor"
  labelTertiary: "tertiaryLabelColor"
  backgroundPanelMacOS: "opaqueWhite"
  backgroundSheetIOS: "systemBackground"
  cardSurface: "systemGray5"
  selectedBorder: "controlAccentColor"
  cardHeader: "sourceAppPrimaryColor"
  cardContent: "textBackgroundColor"
typography:
  body:
    fontFamily: "SF Pro Text"
    fontSize: 13px
    fontWeight: 400
  caption:
    fontFamily: "SF Pro Text"
    fontSize: 11px
    fontWeight: 400
  code:
    fontFamily: "SF Mono"
    fontSize: 12px
    fontWeight: 400
  searchPlaceholder:
    fontFamily: "SF Pro Text"
    fontSize: 13px
    fontWeight: 400
rounded:
  sm: "6px"
  md: "10px"
  lg: "12px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
components:
  card:
    cornerRadius: "{rounded.md}"
    minWidth: "160px"
    maxWidth: "320px"
  panel:
    cornerRadius: "{rounded.lg}"
    material: "hudWindow"
---

# OpenPaste Design System

## Overview

OpenPaste is a clipboard manager that feels like a system feature, not a third-party bolt-on. The design follows Apple Human Interface Guidelines strictly on both platforms. Every interaction should feel native, fast, and invisible until summoned.

Core principles:

1. **Content-first** — items are shown as rich visual previews, never as plain-text list rows
2. **Zero friction** — one keystroke opens the panel; retrieval never interrupts flow
3. **Progressive disclosure** — compact by default; power features revealed contextually
4. **Platform-native** — macOS uses AppKit idioms; iOS uses SwiftUI idioms; both share the same mental model

The defining visual identity is the **bottom shelf**: a horizontal carousel of content preview cards anchored to the bottom of the active screen.

## Colors

Card content uses system light/dark surfaces. The header derives a readable primary color from the source application's icon, with `controlAccentColor` as the fallback when no source app is available.

| Token | macOS source | iOS source | Usage |
|-------|-------------|-----------|-------|
| Accent | `controlAccentColor` | `.tint` | Selected card border, active states |
| Primary label | `labelColor` | `.primary` | Card content text |
| Secondary label | `secondaryLabelColor` | `.secondary` | Card metadata and timestamps |
| Tertiary label | `tertiaryLabelColor` | `.tertiary` | Search placeholders |
| Panel background | `NSVisualEffectView` `.hudWindow` material | `.systemBackground` + `.regularMaterial` | Main panel surface |
| Card header | Source app icon primary color, accent fallback | Source app primary color | Type, relative time, and source icon backdrop |
| Card content | `textBackgroundColor` | `.systemBackground` | Content preview surface |

Pinboard colors use a curated palette of 12 system swatches: red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown.

Increase Contrast setting replaces translucency with opaque backgrounds.

## Typography

System fonts only — SF Pro on both platforms, SF Mono when code is detected in clipboard content.

| Token | Font | Size | Weight |
|-------|------|------|--------|
| Body | SF Pro Text | 13pt | Regular |
| Caption (timestamp/source) | SF Pro Text | 11pt | Regular |
| Code | SF Mono | 12pt | Regular |
| Search placeholder | SF Pro Text | 13pt | Regular |

Dynamic Type is respected on iOS. Font sizes above are baseline defaults; iOS scales proportionally per user preference.

## Layout

### The Bottom Shelf (macOS)

A non-activating `NSPanel` slides up from the bottom of the active display showing a horizontal card carousel.

- Newest item leftmost
- Anchors to bottom of focused screen (follows multi-display)
- Drag top edge to resize height (compact → medium → tall)
- Compact Mode collapses to a thin strip showing only card top edges

### Panel Dimensions

| Property | Value |
|----------|-------|
| Default size | Active display width × 250 pt |
| Minimum height | Compact mode strip (~60pt) |
| Maximum height | User-draggable, capped at 50% of screen height |
| Card gap | 12pt |
| Panel padding | 16pt |

### iOS Layout

- Full-screen view (not overlay panel)
- Horizontal card carousel at top; tap to copy; swipe left to delete, swipe right to pin
- Pinboards via segmented control below carousel
- iPadOS supports multi-column grid option
- Minimum touch target: 44 × 44pt

## Elevation & Depth

- macOS panel floats at `.floating` window level — above normal windows, below modal dialogs
- Cards have no drop shadows by default; shadow appears on hover (deepening) and selection (accent border replaces elevation cue)
- The `.hudWindow` visual-effect surface blends behind the window; system semantic colors preserve legibility across Light, Dark, and Increase Contrast appearances.
- Quick Look previews appear as standard system overlays

## Shapes

| Element | Corner radius |
|---------|--------------|
| Card | 10pt (macOS) / 12pt (iOS) |
| Filter chip | 6pt |
| Panel container | 12pt on the exposed top corners only |
| Color swatch cards | Same as standard cards |

Selected state: accent-color border (2pt) + subtle scale-up (1.03x).

## Components

### Card

Every clipboard item renders as a self-describing preview card.

```
┌─────────────────────────┐
│ Text             [icon]  │
│ 40 seconds ago           │
├─────────────────────────┤
│                         │
│   [content preview]     │
│                         │
│              71 chars   │
└─────────────────────────┘
```

- Header: source-app-derived color, content type, relative timestamp, and source app icon
- Content region: type-specific preview on the system text background
- Footer metadata: type-specific size, character count, domain, or filename
- Width range: 160–320pt

Content type rendering:

| Type | Preview |
|------|---------|
| Plain text | First ~4 lines, monospaced if code detected |
| Rich text | Rendered attributed string, truncated |
| Image | Thumbnail cropped to card bounds, aspect-fill |
| URL | Favicon + page title + domain |
| Color | Full-card swatch with hex value overlay |
| File | Large file-type icon + filename |

### Pinboard Bar

- The Clipboard tab, ordered pinboard tabs, and `+` form one centered control group; 16pt outer insets bound the group and 12pt spacing separates controls.
- `Clipboard` uses `clock.arrow.circlepath`; ordered pinboard tabs scroll horizontally while the 28 × 28pt `+` button stays fixed beside them.
- Each pinboard tab uses a 10pt system-palette dot and 13pt medium-weight name. The selected tab adds a 2pt board-color stroke and a 12%-alpha fill, so text and shape identify state without relying on color alone.
- The palette order is red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, and brown.
- The 280pt anchored editor contains an auto-focused name field, a 6 × 2 accessible swatch grid, duplicate-name feedback, and Cancel/Create or Cancel/Save controls.

### Search Bar

- Search is intentionally absent from the Milestone 3 panel. It becomes visible only with functional filtering in Milestone 4; a dead search control is prohibited.

### Paste Stack Queue

- Thin horizontal indicator above card carousel when stack mode is active
- Numbered chips represent queued items
- Highlight animation on consumed chip

### Keyboard Shortcuts

Global:

| Shortcut | Action |
|----------|--------|
| ⌘⇧V | Toggle history panel |
| ⌘⇧C | Toggle Paste Stack mode |
| ⌘1–9 | Paste Nth most recent item directly |

In-panel:

| Shortcut | Action |
|----------|--------|
| ← / → | Move focused card; Shift extends or collapses the contiguous selection |
| ⌘← / ⌘→ | Cycle with wraparound through Clipboard and ordered pinboards |
| Return | Paste the focused item |
| Shift+Return | Paste the focused item as plain text |
| Space | Quick Look full preview |
| ⌘A | Select all displayed items for pinboard management |
| ⌘⇧N | Open the anchored Create Pinboard editor |
| ⌘E | Edit focused text content in place |
| Delete | Delete the selection, confirming pinned or pinboard content |
| Esc | Dismiss panel |

### Milestone 3 Implementation Notes

- The non-activating bottom shelf uses active `.hudWindow` material with behind-window blending, clear window backing, 12pt rounded top corners, and a 250pt default height.
- Double-clicking the top edge toggles Compact Mode; resizing remains capped at half the active screen height.
- Showing the panel makes `ClipboardPanelView` first responder without activating OpenPaste; `Esc` orders the panel out.
- Cards preserve click-to-paste and external drag representations. Internal item-ID drag payloads add tab drops, board-only carousel reordering, and one-board movement.
- Multi-selection exists for pinboard management. Return, Quick Paste, and plain-text paste activate only the focused item.
- Reduce Motion disables the existing card selection scale effect; pinboard selection and drag insertion markers add no animation.
- Link previews continue using system globe placeholders until an offline metadata cache exists; no network requests are made.

### Empty States

| State | Message |
|-------|---------|
| Clipboard history has no items | `History is empty` |
| Selected pinboard has no items | `Pinboard is empty` |
| Capture paused | Banner: `Capture paused.` with resume button |

## Do's and Don'ts

**Do:**

- Respect Reduce Motion: disable slide/scale animations when set
- Use system materials and translucency on macOS
- Show rich visual previews for every content type
- Keep keyboard-only navigation complete
- Follow system appearance automatically

**Don't:**

- Don't use fixed custom colors for content surfaces; source-app-derived header colors are allowed with a system-accent fallback.
- Don't add third-party fonts
- Don't steal focus from the user's current app
- Don't show plain-text list rows where visual cards belong
- Don't auto-trigger AI processing without explicit user action
