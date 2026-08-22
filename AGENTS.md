# AGENTS.md

Instructions for AI coding agents working on this repository.

## Project Overview

OpenPaste is an open source clipboard manager for macOS (AppKit) and iOS (SwiftUI). A shared Swift Package (`OpenPasteCore`) contains models, clipboard capture, storage, search, sync, and Apple Intelligence logic. Both platform targets consume it.

- **License:** MIT — do not add copyright headers, license banners, or attribution comments to source files
- **Language:** Swift 6 with strict concurrency checking
- **Platforms:** macOS 15+, iOS 17+

## Code Style

- Use Swift API Design Guidelines naming conventions
- Prefer value types (structs) over classes unless reference semantics are required
- Use `async/await` for all asynchronous operations; no Combine publishers or callback closures in new code
- All UI code must respect Dynamic Type, dark mode, and Reduce Motion settings
- Keep files focused: one primary type per file; extensions may live in the same file when tightly coupled
- No force unwraps (`!`) outside of `#if DEBUG` blocks
- Prefer `guard let` over `if let` for early exits
- Access control: default to `private`; widen only when needed

## Architecture Rules

- **Never import UIKit in macOS target code** or AppKit in iOS target code
- **All shared logic belongs in `OpenPasteCore`** — platform targets should contain only view controllers, views, and thin adapters
- **Storage layer** (`OpenPasteCore/Storage/`) is the only module that touches SQLite directly
- **Capture layer** (`OpenPasteCore/Capture/`) is the only module that reads from pasteboard
- **Sync layer** (`OpenPasteCore/Sync/`) is the only module that imports CloudKit
- **Intelligence layer** (`OpenPasteCore/Intelligence/`) is the only module that imports FoundationModels
- New features should extend existing protocols before creating new ones
- Do not introduce third-party dependencies without updating this file and documenting the rationale

## Database Conventions

- All schema changes require a new migration in `OpenPasteCore/Storage/Migrations/`
- Migrations are numbered sequentially and must be idempotent
- FTS5 triggers must be updated whenever `clipboard_items` columns referenced by the index change
- Blob files are content-addressed by SHA-256 hash; never rename or modify blob files after creation
- Pinned items are exempt from retention deletion — never delete a row with a non-null `pinboard_id`

## Testing

- Unit tests live in `OpenPasteCore/Tests/`
- Test files mirror the source structure (e.g., `StorageTests/`, `CaptureTests/`)
- Every new public function or protocol conformance requires at least one unit test
- Run tests with: `xcodebuild test -scheme OpenPasteMacOS -destination 'platform=macOS'`
- Do not commit without passing tests

## Documentation

- Update `BACKLOG.md` checkboxes when completing a feature
- Update `Architecture.md` if adding a new module, changing the data model, or introducing a new framework dependency
- Update `DESIGN.md` if changing visual layout, interaction patterns, or keyboard shortcuts
- Keep README.md accurate when build instructions or project structure change

## Git Conventions

- Branch names: `feat/description`, `fix/description`, `docs/description`
- Commit messages: imperative mood, concise subject line under 72 characters
- Do not commit `.xcuserdata/`, `.DS_Store`, or build artifacts
- Squash merge to main

## What NOT to Do

- Do not add features not listed in `BACKLOG.md` without discussion
- Do not change the SQLite schema without a migration
- Do not add network calls to any third-party service
- Do not store sensitive data (passwords, tokens) in clipboard history
- Do not remove or weaken app exclusion list enforcement
- Do not break iCloud sync compatibility by changing CloudKit record field names once shipped
