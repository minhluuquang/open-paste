# Architecture.md

## Overview

OpenPaste is a native Apple-platform application built in Swift. The macOS app uses AppKit; the iOS/iPadOS app uses SwiftUI. Both share a common Swift Package core for data models, clipboard capture, storage, and sync logic.

```
┌─────────────────────────────────────────────────┐
│                  OpenPasteCore                   │
│  (Swift Package — shared across platforms)       │
│                                                  │
│  ┌────────────┐ ┌──────────┐ ┌───────────────┐  │
│  │ Clipboard   │ │ Storage   │ │ CloudKitSync  │  │
│  │ Capture     │ │ (SQLite)  │ │               │  │
│  ├────────────┤ ├──────────┤ ├───────────────┤  │
│  │ Content      │ │ Retention │ │ Conflict      │  │
│  │ Detection    │ │ Engine    │ │ Resolution    │  │
│  ├────────────┤ ├──────────┤ ├───────────────┤  │
│  │ OCR          │ │ Search     │ │ App           │  │
│  │ (Vision)     │ │ (FTS5)    │ │ Exclusions    │  │
│  └────────────┘ └──────────┘ └───────────────┘  │
│                                                  │
│  ┌──────────────────────────────────────────┐   │
│  │         Apple Intelligence Layer          │   │
│  │  FoundationModels · LanguageModelSession  │   │
│  └──────────────────────────────────────────┘   │
└─────────────────────────────────────────────────┘
         ▲                              ▲
         │                              │
┌────────┴────────┐          ┌──────────┴──────────┐
│   macOS App      │          │   iOS / iPadOS App   │
│   (AppKit +      │          │   (SwiftUI +         │
│    SwiftUI views)│          │    Keyboard Ext.)    │
└─────────────────┘          └─────────────────────┘
```

## Project Structure

```
OpenPaste/
├── OpenPasteCore/              # Shared Swift Package
│   ├── Sources/
│   │   ├── Models/             # ClipboardItem, Pinboard, Tag, DeviceInfo
│   │   ├── Capture/            # NSPasteboard observer, content type detection
│   │   ├── Storage/             # SQLite schema initializer, wrapper, blob store
│   │   ├── Search/             # FTS5 integration, OCR indexing
│   │   ├── Sync/               # CloudKit CKSyncEngine wrapper
│   │   ├── Retention/          # Retention policy engine
│   │   ├── Intelligence/       # Foundation Models wrappers, @Generable types
│   │   └── Utilities/          # Hashing, formatting, image processing
│   └── Tests/
├── macOS/
│   ├── OpenPaste/              # Main macOS app target
│   │   ├── AppDelegate.swift
│   │   ├── Panel/              # Bottom shelf panel window controller
│   │   ├── Cards/              # Card views per content type
│   │   ├── Pinboards/          # Pinboard UI
│   │   ├── Search/             # Search UI + filter chips
│   │   ├── Stack/              # Paste Stack UI
│   │   ├── Settings/           # Preferences window
│   │   └── MenuBar/            # Status bar item
│   └── OpenPasteQuickLook/     # Quick Look extension (if needed)
├── iOS/
│   ├── OpenPaste/              # Main iOS app target (SwiftUI)
│   │   ├── Views/              # History, pinboards, search, settings
│   │   ├── Cards/              # Reusable card components
│   │   └── Keyboard/           # Paste Keyboard extension target
│   └── OpenPasteWidget/        # Optional: home screen widget showing recent items
├── SharedResources/
│   ├── Assets.xcassets
│   └── Localizable.xcstrings
└── Tools/
    └── swiftlint.yml
```

## Data Model

### Core Entities

```swift
struct ClipboardItem: Identifiable, Codable {
    let id: UUID
    let contentType: ContentType          // .text, .richText, .image, .url, .color, .file
    let contentData: Data                 // raw payload or file reference
    var searchText: String?               // extracted text (including OCR)
    var sourceAppBundleID: String?
    var sourceAppName: String?
    var createdAt: Date
    var deviceID: String                  // originating device identifier
    var pinnedPinboardID: UUID?
    var metadata: [String: String]        // extensible key-value pairs
}

struct Pinboard: Identifiable, Codable {
    let id: UUID
    var name: String
    var colorIndex: Int                   // index into curated palette
    var sortOrder: Int
}
```

### SQLite Schema

OpenPaste uses one SQLite metadata database and an adjacent content-addressed blob directory. `SQLiteStorage` receives the database path, `SQLiteSchema` creates the current disposable development schema, and `BlobStore` stores immutable binary payloads beside it using SHA-256 filenames:

```sql
CREATE TABLE clipboard_items (
    id TEXT PRIMARY KEY,
    content_type TEXT NOT NULL,
    content_hash TEXT NOT NULL,
    search_text TEXT,
    source_app_bundle_id TEXT,
    source_app_name TEXT,
    created_at REAL NOT NULL,
    device_id TEXT NOT NULL,
    pinned_pinboard_id TEXT,
    metadata TEXT NOT NULL,
    is_in_history INTEGER NOT NULL DEFAULT 1
        CHECK (is_in_history IN (0, 1)),
    pinboard_position INTEGER
);

CREATE TABLE pinboards (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    name_key TEXT NOT NULL UNIQUE,
    color_index INTEGER NOT NULL,
    sort_order INTEGER NOT NULL
);

CREATE INDEX clipboard_items_history_created_at
    ON clipboard_items(is_in_history, created_at DESC);
CREATE INDEX clipboard_items_pinboard_position
    ON clipboard_items(pinned_pinboard_id, pinboard_position);

CREATE VIRTUAL TABLE clipboard_items_fts USING fts5(
    search_text,
    content = 'clipboard_items',
    content_rowid = 'rowid',
    tokenize = 'unicode61 remove_diacritics 2'
);
```

The table schema is current-only. Development databases are disposable; reset the local
database after changing these tables. Compatibility migrations are limited to repairing
derived data that can be rebuilt from the current tables. An item belongs to at most one
pinboard. Ordered membership lives only in
`clipboard_items.pinned_pinboard_id` and `pinboard_position`; there is no multi-board
join table or item-ID array in `Pinboard`. `is_in_history` independently controls
Clipboard visibility. Retention physically deletes an expired unpinned row but changes
an expired pinned row to `is_in_history = 0`, preserving board membership and order.
`clipboard_items_fts` is an external-content FTS5 index. Insert, delete, and
`search_text` update triggers keep it synchronized with `clipboard_items`, including
duplicate recaptures and later OCR updates.
`SQLiteSchema` user version 1 rebuilds that derived index once for databases created
before FTS5 indexing, preventing delete triggers from encountering missing index rows.
Unpinning a board-only row deletes it so storage never retains an unreachable item.

## Clipboard Capture Pipeline

```
NSPasteboard.changeCount change detected (polling timer: 0.5s)
    │
    ▼
Read pasteboard contents → detect best content type
    │
    ▼
Check app exclusion list → skip if source bundle ID matches
    │
    ▼
Persist the captured payload and returned stored UUID
    │
    ├──────────────► Run retention and refresh visible collections immediately
    │
    └─ image only: analyze text asynchronously with VisionKit `ImageAnalyzer`
                       │
                       ▼
                 Update `search_text` only if the stored UUID still exists
                       │
                       ▼
                 Refresh active search after a nonempty OCR update
```

## Clipboard Search Flow

`ClipboardSearchRequest` carries free text plus Type, App, Device, Date, and Pinboard
filters into `SQLiteStorage`. The storage layer compiles bound FTS5 word-prefix and
complete-phrase expressions, searches all reachable rows rather than the selected
collection, and returns every Clipboard or pinboard location for each result.

The macOS `ClipboardSearchSession` debounces query edits and uses a monotonically
increasing generation to reject stale results and errors. `AppDelegate` owns one global
search session, reruns it after captures and mutations, and restores the pre-search
collection when search ends. Image cards reuse one VisionKit `ImageAnalysis` per item
within the session; `ImageAnalysisOverlayView` selects transcript ranges matching the
free-text query and discards late analysis when cards or sessions change.


### Milestone 3 macOS Clipboard Library Flow

`PanelWindowController` owns the transient, focus-trapping translucent panel shell,
fixed display-width sizing, and `ClipboardPanelView`. `ClipboardPanelView` composes
`PinboardBarView` above ordered `ClipboardCardView`s and forwards collection selection,
focused-item activation, multi-selection management, deletion, editing, and drag commits
to the app delegate.

`ClipboardLibraryService` caches visible history, ordered pinboards, and loaded board
items behind `StorageServicing`. `AppDelegate` owns the panel-session
`ClipboardCollectionSelection`, preserves it across hide/show, and falls back to
Clipboard when the selected board disappears. Pinboard mutations cross one throwing
`ClipboardPanelPinboardAction` delegate seam; the service refreshes affected caches only
after the SQLite transaction succeeds. `PasteService` stages the focused item from the
currently displayed collection before sending a synthetic ⌘V event to the previously
frontmost application.

### Content Type Priority

When the pasteboard contains multiple representations, resolve in this order:
1. File URL (if `NSPasteboard.PasteboardType.fileURL` present)
2. Color (if `NSColor` type present)
3. Image (if TIFF/PNG present and no text representation)
4. URL (if URL type present and distinct from text)
5. Rich text (if RTF/HTML present)
6. Plain text

## iCloud Sync Architecture

Uses CloudKit private database via `CKSyncEngine` (introduced WWDC23). No custom server needed.

```
Local SQLite write
    │
    ▼
SyncQueue (serial operation queue)
    │
    ▼
CKSyncEngine event handler
    ├── .accountAvailable → begin batch upload of pending changes
    ├── .sentRecord → mark local item as synced
    ├── .receivedRecord → upsert into local DB, emit UI refresh
    └── .conflict → resolve last-write-wins (compare createdAt timestamps)
```

- Binary blobs uploaded as `CKAsset` referencing temporary files
- Each device registers a unique `deviceID` persisted in Keychain
- Items are never deleted remotely by one device's retention policy alone; deletion propagates as tombstones processed by all devices before purge

## Apple Intelligence Integration

Uses the Foundation Models framework (iOS 26 / macOS Tahoe 26+, on-device).

```swift
import FoundationModels

let session = LanguageModelSession()

// Summarize long copied text
let summary = try await session.respond(to: "Summarize this text: \(item.text)")

// Structured extraction with @Generable types
@Generable
struct ExtractedLink {
    @Guide(description: "The URL found in the text")
    var url: String
}

// Tool calling for natural-language history search
session.tools.append(HistorySearchTool(database: storage))
```

- AI features degrade gracefully: if the model is unavailable (unsupported hardware), all AI buttons hidden
- No network calls made by AI layer; strictly on-device inference
- User must explicitly tap an AI action button on a card; no automatic/background AI processing

## Security & Privacy

| Concern | Approach |
|---------|----------|
| Sensitive apps | Configurable exclusion list by bundle ID; captures silently skipped |
| Encryption at rest | Relies on FileVault (full-disk encryption) and CloudKit's built-in encryption |
| Network access | Zero third-party network calls; only CloudKit and Apple Intelligence (on-device) |
| Password fields | Pasteboard reads from password managers blocked via exclusion list |
| Pause capture | Global toggle stops all capture immediately |

## Build & Distribution

| Aspect | Decision |
|--------|----------|
| Minimum macOS version | macOS 15 (Sequoia) — Foundation Models requires macOS 26 but features gate at runtime |
| Minimum iOS version | iOS 17 — Foundation Models gated at runtime |
| Swift version | Swift 6 strict concurrency |
| Package manager | Swift Package Manager for dependencies |
| Dependencies | Minimal — prefer system frameworks. Possible: GRDB.swift for SQLite |
| CI | GitHub Actions: build both targets, run unit tests on macOS runner |
| Distribution | Direct download (.dmg, signed + notarized) + Mac App Store + TestFlight for iOS |

## Extension Points (Community Contributions)

Designed for community contribution from day one:

1. **Card renderers** — new content types added by conforming to a `CardRendering` protocol
2. **Search filters** — custom filter providers registered via a plugin registry
3. **AI actions** — additional on-device intelligence actions contributed as `IntelligenceAction` implementations
4. **Themes** — accent overrides and card styling variations via a theme protocol (respecting HIG baseline)

All extension points documented in `CONTRIBUTING.md` with example implementations.
