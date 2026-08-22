# OpenPaste

An open source clipboard manager for macOS and iOS. Built natively in Swift. MIT licensed.

OpenPaste captures everything you copy — text, images, links, files, colors — and presents it as a visual shelf of cards. Search across your full history (including text inside screenshots), organize items into pinboards, queue sequential pastes, and sync seamlessly across your Apple devices via iCloud.

## Features

- **Unlimited clipboard history** with configurable retention (days to unlimited)
- **Visual card carousel** — every item rendered as a rich preview, not a plain-text list
- **Pinboards** — named, color-coded collections for snippets and assets you reuse
- **Full-text search** including OCR inside images (Vision Live Text)
- **Paste Stack** — queue multiple items, paste them one-by-one in order
- **iCloud sync** across Mac, iPhone, and iPad (private database, no third-party servers)
- **Paste Keyboard** for iOS — bring your clipboard history into any app
- **Apple Intelligence** — on-device summarization, extraction, and natural-language history search
- **Privacy-first** — app exclusion list, pause capture, zero third-party network calls

## Platforms

| Platform | Minimum Version | UI Framework |
|----------|----------------|--------------|
| macOS | 15 (Sequoia) | AppKit + SwiftUI |
| iOS / iPadOS | 17 | SwiftUI |

Apple Intelligence features require macOS 26 / iOS 26 with supported hardware. The app runs fully on older versions — AI buttons are simply hidden.

## Project Structure

See [Architecture.md](Architecture.md) for the full technical breakdown.

```
OpenPasteCore/     Shared Swift Package (models, capture, storage, sync, AI)
macOS/             macOS app target (AppKit)
iOS/               iOS/iPadOS app target (SwiftUI) + Paste Keyboard extension
```

## Documentation

| File | Contents |
|------|----------|
| [BACKLOG.md](BACKLOG.md) | Roadmap and feature milestones |
| [DESIGN.md](DESIGN.md) | UI/UX specification, card design system, interaction model |
| [Architecture.md](Architecture.md) | Technical architecture, data model, sync design |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to contribute (coming soon) |

## Building

Requires Xcode 16+ with Swift 6.

```bash
git clone https://github.com/YOUR_USERNAME/OpenPaste.git
cd OpenPaste
open OpenPaste.xcodeproj
```

Select the macOS or iOS scheme and build. No additional setup required — all dependencies resolve via Swift Package Manager.

## License

MIT. See [LICENSE](LICENSE).
