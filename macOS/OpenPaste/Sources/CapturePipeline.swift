import Foundation
import OpenPasteCore

actor CapturePipeline {
    private let captureService: ClipboardCapturing
    private let exclusions: AppExclusionList
    private let storage: StorageServicing
    private let retentionEngine: RetentionManaging
    private var retentionPolicy = RetentionPolicy.unlimited
    private(set) var isPaused = false
    private var pendingSuppressedCaptures = 0
    var onInsert: (@Sendable () -> Void)?

    init(
        captureService: ClipboardCapturing,
        exclusions: AppExclusionList,
        storage: StorageServicing,
        retentionEngine: RetentionManaging = RetentionEngine()
    ) {
        self.captureService = captureService
        self.exclusions = exclusions
        self.storage = storage
        self.retentionEngine = retentionEngine
    }

    func setInsertHandler(_ handler: (@Sendable () -> Void)?) {
        onInsert = handler
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
    }

    func togglePaused() -> Bool {
        isPaused.toggle()
        return isPaused
    }

    func setRetentionPolicy(_ policy: RetentionPolicy) {
        retentionPolicy = policy
    }

    /// Marks one upcoming pasteboard change as self-initiated (OpenPaste staging
    /// an item to paste it elsewhere). The next observed change is consumed —
    /// the capture service advances its changeCount baseline, the result is
    /// dropped — instead of being stored as a new history entry.
    ///
    /// Tradeoff (same as other clipboard managers): two pastes coalesced into a
    /// single observer tick leave a surplus token that swallows one later real
    /// copy. Single activation per paste makes this unreachable in practice.
    func suppressNextCapture() {
        pendingSuppressedCaptures += 1
    }

    func cancelSuppressedCapture() {
        guard pendingSuppressedCaptures > 0 else { return }
        pendingSuppressedCaptures -= 1
    }

    func processPasteboardChange() async {
        guard !isPaused else { return }
        if pendingSuppressedCaptures > 0 {
            _ = await captureService.captureItem()
            pendingSuppressedCaptures -= 1
            return
        }
        guard let item = await captureService.captureItem() else { return }
        await insert(item)
    }

    func insert(_ item: ClipboardItem) async {
        guard !exclusions.isExcluded(item.sourceAppBundleID) else { return }

        do {
            try storage.insert(item)
            let historyItems = try storage.fetchHistoryItems()
            let expiredIDs = retentionEngine.itemIDsToExpire(policy: retentionPolicy, on: historyItems)
            try storage.expireHistoryItems(ids: expiredIDs)
            onInsert?()
        } catch {
            NSLog("OpenPaste capture pipeline failed: \(error.localizedDescription)")
        }
    }
}
