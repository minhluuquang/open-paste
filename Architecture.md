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
│   │   ├── Storage/            # SQLite wrapper, migrations, blob store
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
    var items: [UUID]                     // ordered references to ClipboardItems
}
```

### SQLite Schema

OpenPaste currently uses one SQLite metadata database and an adjacent content-addressed blob directory. `SQLiteStorage` receives the database path, and `BlobStore` stores binary payloads beside it using SHA-256 filenames. FTS5 search is planned for Milestone 4 and is not present in migration 001.

Migration 001 currently creates:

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
    metadata TEXT NOT NULL
);

CREATE TABLE pinboards (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    color TEXT NOT NULL,
    created_at REAL NOT NULL
);

CREATE TABLE tags (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL
);

CREATE TABLE clipboard_item_tags (
    item_id TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
    tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
    PRIMARY KEY (item_id, tag_id)
);

CREATE TABLE migrations (
    version INTEGER PRIMARY KEY,
    applied_at REAL NOT NULL
);
```

Milestone 3 will evolve pinboards to support ordered membership and multiple boards per item:

```sql
ALTER TABLE pinboards ADD COLUMN color_index INTEGER NOT NULL DEFAULT 0;
ALTER TABLE pinboards ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;

CREATE TABLE pinboard_items (
    pinboard_id TEXT NOT NULL REFERENCES pinboards(id),
    item_id TEXT NOT NULL REFERENCES clipboard_items(id),
    position INTEGER NOT NULL,
    PRIMARY KEY (pinboard_id, item_id)
);
```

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
Extract searchable text (direct text or Vision OCR for images)
    │
    ▼
Hash content → check for duplicate (same hash = update timestamp only)
    │
    ▼
Write blob (if large) or inline text (if small)
Insert row into SQLite
Trigger FTS5 index update
    │
    ▼
Emit pipeline insertion callback → AppDelegate refreshes HistoryService → UI refreshes card carousel

### Milestone 2 macOS Panel Flow

`PanelWindowController` owns the non-activating panel shell, resize handle, compact-mode
state, and `HistoryPanelView`. `HistoryPanelView` renders ordered `ClipboardCardView`s and
forwards selection/activation/deletion/editing events to the app delegate.
`HistoryService` reads and orders storage data, while `PasteService` stages either the
original representation or a UTF-8 text fallback onto the general pasteboard before
sending a synthetic ⌘V event to the previously frontmost application.
Queue CloudKit record for background sync
```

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
