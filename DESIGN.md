# DESIGN.md

## Design Philosophy

OpenPaste is a clipboard manager that feels like a system feature, not a third-party bolt-on. The design follows Apple Human Interface Guidelines strictly on both platforms. Every interaction should feel native, fast, and invisible until summoned.

Core principles:

1. **Content-first** — items are shown as rich visual previews, never as plain-text list rows
2. **Zero friction** — one keystroke opens the panel; retrieval never interrupts flow
3. **Progressive disclosure** — compact by default; power features revealed contextually
4. **Platform-native** — macOS uses AppKit idioms; iOS uses SwiftUI idioms; both share the same mental model

## Signature Layout: The Bottom Shelf

The defining visual identity. A panel slides up from the bottom of the active screen showing a horizontal carousel of cards.

- Newest item leftmost
- Panel anchors to bottom of current display (follows focused screen in multi-display setups)
- Drag top edge to resize height (compact → medium → tall)
- Compact Mode: panel collapses to a thin strip showing only card thumbnails' top edges

### Panel Behavior

| Property | Value |
|----------|-------|
| Window class | Non-activating `NSPanel` (macOS) |
| Level | `.floating` (above normal windows, below modal) |
| Animation | Slide up 200ms ease-out; slide down 150ms ease-in |
| Dismiss | Esc key, click outside, or toggle shortcut |
| Focus | Does not steal focus from current app |

## Card Design System

Each clipboard item renders as a self-describing preview card.

### Card Anatomy

```
┌─────────────────────────┐
│                         │
│   [content preview]     │
│                         │
│─────────────────────────│
│ 🔧 Safari · 2m ago     │
└─────────────────────────┘
```

- Top region: content preview (varies by type)
- Bottom bar: source app icon + name, relative timestamp
- Corner radius: 10pt (macOS), 12pt (iOS)
- Minimum card width: 160pt; maximum: 320pt
- Gap between cards: 8pt
- Selected state: accent-color border (2pt) + subtle scale-up (1.03x)
- Hover state: slight brightness lift + shadow deepening

### Content Type Previews

| Type | Preview rendering |
|------|-------------------|
| Plain text | First ~4 lines, monospaced if code detected |
| Rich text | Rendered attributed string, truncated |
| Image | Thumbnail cropped to card bounds, aspect-fill |
| URL | Favicon + page title + domain, styled like a bookmark card |
| Color | Full-card color swatch with hex value overlay |
| File | Large file-type icon + filename |

## Typography

- macOS: SF Pro Text for UI labels, SF Mono for code-detected text
- iOS: SF Pro (system default), SF Mono for code
- Card timestamp/source: 11pt secondary label color
- Search field placeholder: 13pt tertiary label

## Color & Materials

- Follow system appearance (dark/light) automatically
- macOS panel background: `NSVisualEffectView` with `.hudWindow` material and `.behindWindow` blending
- iOS sheet background: `.systemBackground` with `.regularMaterial`
- Accent color: user's system accent preference (no custom override)
- Pinboard colors: user-selectable from a curated palette of 12 swatches (system red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown)
- Selected card border: `controlAccentColor`

## Keyboard Interaction Model

Keyboard-first design with full mouse parity.

### Global Shortcuts

| Shortcut | Action |
|----------|--------|
| ⌘⇧V | Toggle history panel |
| ⌘⇧C | Toggle Paste Stack mode |
| ⌘1–9 | Paste Nth most recent item directly (without opening panel) |

### In-Panel Shortcuts

| Shortcut | Action |
|----------|--------|
| ← / → | Navigate cards |
| ↑ / ↓ | Switch between history and pinboards rows |
| Enter / ⌘V | Paste selected item |
| Shift+Enter | Paste as plain text |
| Space | Quick Look full preview |
| ⌘E | Edit text content in place |
| ⌘P | Pin/unpin to active pinboard |
| Delete | Remove item from history |
| Tab | Focus search field |
| Esc | Dismiss panel |

## Search UX

- Search field at top of panel, always visible but not focused by default
- Filter chips appear below search when active (removable individually)
- Results update instantly (debounced 150ms)
- Matching text highlighted within card previews
- OCR results from images included transparently — no separate "search inside images" toggle needed

## Paste Stack UX

- When stack mode active, a thin horizontal queue indicator appears above the card carousel
- Each queued item shows as a small numbered chip
- Pressing paste trigger advances to next queued item with a brief highlight animation on the consumed chip
- Stack dismisses automatically when all items consumed or user toggles off

## iOS-Specific Design

- History presented as a full-screen view (not an overlay panel)
- Horizontal card carousel at top; tap to copy; swipe left to delete, swipe right to pin
- Pinboards accessible via segmented control below carousel
- Paste Keyboard extension: minimal toolbar-style keyboard showing recent 9 items as thumbnails; tap inserts into text field
- iPadOS: same carousel layout but supports multi-column grid option and hardware keyboard shortcuts matching macOS

## Accessibility Requirements

- All interactive elements have VoiceOver accessibility labels
- Dynamic Type respected on iOS
- Keyboard-only navigation complete on macOS (no mouse-required interactions)
- Reduced Motion setting honored: disable slide/scale animations
- Increase Contrast setting: replace translucency with opaque backgrounds
- Minimum touch target: 44×44pt on iOS

## Empty States

| State | Message |
|-------|---------|
| No history yet | "Copy something and it'll appear here." |
| No search results | "Nothing matches your search." |
| Capture paused | Banner across panel: "Capture paused." with resume button |

## Error States

| Scenario | Behavior |
|----------|----------|
| iCloud sync unavailable | Status indicator turns gray; local-only operation continues normally |
| Sync conflict | Silent last-write-wins resolution; no user interruption |
| Storage limit reached | Oldest items silently deleted per retention policy; no prompt |
