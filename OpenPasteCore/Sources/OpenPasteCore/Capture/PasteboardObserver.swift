import Foundation

public protocol PasteboardObserving: Sendable {
    func start()
    func stop()
}

public final class PasteboardObserver: PasteboardObserving, @unchecked Sendable {
    private var timer: Timer?
    private let interval: TimeInterval
    private let onCapture: @Sendable () -> Void

    public init(interval: TimeInterval = 0.5, onCapture: @escaping @Sendable () -> Void) {
        self.interval = interval
        self.onCapture = onCapture
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [onCapture] _ in
            onCapture()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }
}
