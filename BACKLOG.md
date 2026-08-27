# BACKLOG.md

## Product Definition

**OpenPaste** is an open source clipboard manager for macOS and iOS that matches the feature depth, visual polish, and UX of Paste (pasteapp.io). Built natively in Swift/AppKit (macOS) and SwiftUI (iOS). MIT licensed. Designed for community contribution from day one.

**Target user:** general users who copy-paste across apps and devices daily.

## Milestone 1 — Core Clipboard Engine (macOS)

- [x] Global pasteboard observer using `NSPasteboard.changeCount` polling
- [x] Capture text, rich text, URLs, images (TIFF/PNG), file references, colors
- [x] Content type detection and metadata extraction (source app, timestamp, size)
- [x] SQLite database schema for items, pinboards, tags
- [x] Binary blob storage for images/files with content-addressable hashing
- [x] Retention engine: configurable day-count to unlimited; silent deletion of oldest items when storage limit reached
- [x] App exclusion list: ignore captures from specified bundle IDs (password managers, etc.)
- [x] Pause/resume capture toggle (menu bar + keyboard shortcut)

## Milestone 2 — Visual History Panel (macOS)

- [x] Bottom-anchored panel window (non-activating `NSPanel`, `.floating` level)
- [x] Horizontal card carousel showing rich previews per content type:
  - [x] Text excerpt cards (formatted, truncated)
  - [x] Image thumbnail cards
  - [x] Link preview cards with domain placeholder
    - [ ] Offline favicon and metadata cache
  - [x] Color swatch cards
  - [x] File icon cards
- [x] Source app badge + relative timestamp on each card
- [x] Keyboard navigation (arrow keys, ⌘1–9 quick paste)
- [x] Click-to-paste interaction
- [x] Drag-and-drop from panel into any app
- [x] Paste-as-plain-text (Shift+Enter or configurable shortcut)
- [x] Panel resize by dragging top edge; Compact Mode collapse
- [x] Quick Look full preview (Space key)
- [x] In-place text editing (⌘E)

## Milestone 3 — Pinboards

- [ ] Named collections with color labels
- [ ] Add/remove/reorder items within a pinboard
- [ ] Pinboard tabs in the history panel
- [ ] Drag item from history to pinboard
- [ ] Pinboard items persist outside retention policy

## Milestone 4 — Search & Filters

- [ ] Full-text search across text content (SQLite FTS5)
- [ ] Search inside images via VisionKit Live Text (`ImageAnalyzer`)
- [ ] Filter chips: content type, source app, device, date range
- [ ] Instant search-as-you-type with debouncing

## Milestone 5 — Paste Stack

- [ ] Queue mode: collect multiple items in order
- [ ] Sequential paste: each trigger pastes next queued item
- [ ] Visual queue indicator in panel
- [ ] Toggle shortcut (⌘⇧C default); stack clears when dismissed

## Milestone 6 — iCloud Sync (macOS ↔ iOS)

- [ ] CloudKit container setup (private database)
- [ ] `CKRecord` schema mirroring SQLite model
- [ ] Background sync via `CKSyncEngine`
- [ ] Conflict resolution (last-write-wins with timestamp tiebreak)
- [ ] Binary asset sync via `CKAsset`
- [ ] Sync status indicator (syncing / up to date / offline)
- [ ] Device identification (each item tagged with originating device name)

## Milestone 7 — iOS/iPadOS App (SwiftUI)

- [ ] SwiftUI history view with card carousel (horizontal ScrollView)
- [ ] Tap-to-copy, swipe actions (pin, delete)
- [ ] Pinboards view
- [ ] Search view with filters
- [ ] Settings: retention, exclusions, sync toggle
- [ ] iPadOS: multi-column layout, keyboard shortcuts, drag-and-drop
- [ ] Paste Keyboard extension (custom keyboard providing clipboard history in any app)

## Milestone 8 — Apple Intelligence Integration

- [ ] On-device summarization of long copied text using Foundation Models framework (`FoundationModels` import, `LanguageModelSession`)
- [ ] Guided generation for structured extraction (e.g., extract URLs, emails, code snippets from copied text) using `@Generable` types
- [ ] Streaming AI responses inline in the panel (summarize/translate/polish buttons on selected card)
- [ ] Tool calling: let the model query clipboard history for "find that link I copied yesterday" natural-language search
- [ ] Graceful degradation when Apple Intelligence unavailable (older hardware): hide AI affordances, no crash

## Milestone 9 — Polish & Community

- [x] Menu bar app with status icon and quick actions
- [ ] Dark mode / light mode following system appearance
- [ ] Accessibility audit (VoiceOver labels, Dynamic Type on iOS, keyboard-only navigation)
- [ ] Localization scaffolding (String Catalogs, at least en + one more)
- [ ] CONTRIBUTING.md, code style guide (SwiftFormat config), CI pipeline (GitHub Actions: build both platforms, run unit tests)
- [ ] Plugin-ready architecture documented extension points (see Architecture.md)
- [ ] App icon + marketing site placeholder

## Explicitly Cut

| Feature | Reason |
|---------|--------|
| Team-shared pinboards | Requires accounts, backend infrastructure, moderation. Out of scope. |
| Windows/Linux support | Native Swift/AppKit chosen for HIG fidelity. |
| Third-party cloud LLM calls | Apple Intelligence only; no API keys, no cost, no privacy trade-off. |
| MCP server exposure | Security risk exposing clipboard history to external tools. Not planned. |

## License

MIT. See LICENSE file.
