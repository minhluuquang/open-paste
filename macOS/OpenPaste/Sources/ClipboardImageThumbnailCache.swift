import AppKit
import ImageIO
import OpenPasteCore

/// A downsampled image thumbnail and orientation-correct source dimensions.
struct ClipboardImageThumbnail: @unchecked Sendable {
    let image: NSImage
    let pixelWidth: Int
    let pixelHeight: Int
    let cost: Int
}

struct ClipboardDecodedThumbnail: @unchecked Sendable {
    let image: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
}

/// Coalesces bounded off-main image downsampling by clipboard item identifier.
@MainActor
final class ClipboardImageThumbnailCache {
    static let shared = ClipboardImageThumbnailCache()
    typealias DecodeThumbnail = @Sendable (Data, Int) -> ClipboardDecodedThumbnail?

    private struct Entry {
        let contentHash: String
        let task: Task<ClipboardImageThumbnail?, Never>
    }

    private let cache = NSCache<NSUUID, ThumbnailBox>()
    private let decodeThumbnail: DecodeThumbnail
    private var entries: [UUID: Entry] = [:]

    init(decodeThumbnail: @escaping DecodeThumbnail = ClipboardImageThumbnailCache.downsample) {
        self.decodeThumbnail = decodeThumbnail
        cache.totalCostLimit = 32 * 1_024 * 1_024
    }

    func thumbnail(for item: ClipboardItem) async -> ClipboardImageThumbnail? {
        if let cached = cache.object(forKey: item.id as NSUUID)?.value {
            return cached
        }
        let contentHash = await Task.detached(priority: .utility) {
            ContentHasher.sha256Hex(item.contentData)
        }.value
        let task: Task<ClipboardImageThumbnail?, Never>
        if let entry = entries[item.id], entry.contentHash == contentHash {
            task = entry.task
        } else {
            entries[item.id]?.task.cancel()
            let imageData = item.contentData
            let decodeThumbnail = decodeThumbnail
            task = Task {
                guard let decoded = await Task.detached(priority: .userInitiated, operation: {
                    decodeThumbnail(imageData, 480)
                }).value,
                !Task.isCancelled else {
                    return nil
                }
                let image = NSImage(
                    cgImage: decoded.image,
                    size: NSSize(width: decoded.image.width, height: decoded.image.height)
                )
                let thumbnail = ClipboardImageThumbnail(
                    image: image,
                    pixelWidth: decoded.pixelWidth,
                    pixelHeight: decoded.pixelHeight,
                    cost: decoded.image.bytesPerRow * decoded.image.height
                )
                self.cache.setObject(
                    ThumbnailBox(thumbnail),
                    forKey: item.id as NSUUID,
                    cost: thumbnail.cost
                )
                return thumbnail
            }
            entries[item.id] = Entry(contentHash: contentHash, task: task)
        }
        return await task.value
    }

    func invalidate(itemIDs: Set<UUID>) {
        for itemID in itemIDs {
            entries.removeValue(forKey: itemID)?.task.cancel()
            cache.removeObject(forKey: itemID as NSUUID)
        }
    }

    nonisolated static func downsample(
        _ imageData: Data,
        maximumPixelSize: Int
    ) -> ClipboardDecodedThumbnail? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let rawWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let rawHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let swapsDimensions = orientation >= 5 && orientation <= 8
        let pixelWidth = swapsDimensions ? rawHeight.intValue : rawWidth.intValue
        let pixelHeight = swapsDimensions ? rawWidth.intValue : rawHeight.intValue
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            return nil
        }
        return ClipboardDecodedThumbnail(
            image: image,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
    }
}

private final class ThumbnailBox: NSObject {
    let value: ClipboardImageThumbnail

    init(_ value: ClipboardImageThumbnail) {
        self.value = value
    }
}
