#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif
import Foundation

public protocol PasteboardReading: Sendable {
    var changeCount: Int { get }
    func data(forType type: String) -> Data?
    func strings() -> [String]
    #if os(macOS)
    func color() -> NSColor?
    func image() -> NSImage?
    #endif
}

public struct SystemPasteboardReader: PasteboardReading, Sendable {
    public init() {}

    public var changeCount: Int {
        #if os(macOS)
        NSPasteboard.general.changeCount
        #else
        0
        #endif
    }

    public func data(forType type: String) -> Data? {
        #if os(macOS)
        NSPasteboard.general.data(forType: NSPasteboard.PasteboardType(type))
        #else
        nil
        #endif
    }

    public func strings() -> [String] {
        #if os(macOS)
        (NSPasteboard.general.string(forType: .string).map { [$0] }) ?? []
        #else
        []
        #endif
    }

    #if os(macOS)
    public func color() -> NSColor? {
        guard let data = data(forType: "public.color") else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data)
    }

    public func image() -> NSImage? {
        guard let data = data(forType: UTType.tiff.identifier) else { return nil }
        return NSImage(data: data)
    }
    #endif
}

public protocol PasteboardObserving: Sendable {
    func start()
    func stop()
}

public final class PasteboardObserverTimer: @unchecked Sendable {
    private var timer: Timer?
    private let interval: TimeInterval
    private let onTick: @Sendable () -> Void

    public init(interval: TimeInterval, onTick: @escaping @Sendable () -> Void) {
        self.interval = interval
        self.onTick = onTick
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [onTick] _ in
            onTick()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }
}

public struct PasteboardObserver: PasteboardObserving, Sendable {
    private let interval: TimeInterval
    private let onTick: @Sendable () -> Void

    public init(interval: TimeInterval = 0.5, onTick: @escaping @Sendable () -> Void) {
        self.interval = interval
        self.onTick = onTick
    }

    public func start() {
        let observer = PasteboardObserverTimer(interval: interval, onTick: onTick)
        MainActor.assumeIsolated {
            observer.start()
        }
    }

    public func stop() {}
}
