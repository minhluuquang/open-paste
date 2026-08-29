import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

private actor ControlledSearchExecutor {
    private var continuations: [String: CheckedContinuation<[ClipboardSearchResult], any Error>] = [:]
    private var cancelledQueries = Set<String>()

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                continuations[request.query] = continuation
            }
        } onCancel: {
            Task { await self.recordCancellation(for: request.query) }
        }
    }

    func waitUntilPending(_ query: String) async {
        while continuations[query] == nil {
            await Task.yield()
        }
    }

    func waitUntilCancelled(_ query: String) async {
        while !cancelledQueries.contains(query) {
            await Task.yield()
        }
    }

    private func recordCancellation(for query: String) {
        cancelledQueries.insert(query)
    }

    func succeed(_ query: String, with results: [ClipboardSearchResult]) {
        continuations.removeValue(forKey: query)?.resume(returning: results)
    }

    func fail(_ query: String, with error: any Error) {
        continuations.removeValue(forKey: query)?.resume(throwing: error)
    }
}

private actor SearchInvocationRecorder {
    private var queries: [String] = []

    func record(_ query: String) {
        queries.append(query)
    }

    func waitForCount(_ count: Int) async {
        while queries.count < count {
            await Task.yield()
        }
    }

    var count: Int {
        queries.count
    }
}

private enum ControlledSearchError: Error {
    case unavailable
}

@MainActor
struct ClipboardSearchSessionTests {
    @Test func rejectsOutOfOrderStaleResults() async {
        let executor = ControlledSearchExecutor()
        let session = ClipboardSearchSession(debounce: .zero) { request in
            try await executor.search(request)
        }
        var callbacks: [(String, [UUID])] = []
        session.onResults = { request, _, results in
            callbacks.append((request.query, results.map(\.item.id)))
        }
        let oldItem = makeItem("old")
        let newItem = makeItem("new")

        session.submit(ClipboardSearchRequest(query: "old"), revision: 1, mode: .immediate)
        await executor.waitUntilPending("old")
        session.submit(ClipboardSearchRequest(query: "new"), revision: 1, mode: .immediate)
        await executor.waitUntilPending("new")
        await executor.succeed(
            "new",
            with: [ClipboardSearchResult(item: newItem, locations: [.history])]
        )
        await executor.succeed(
            "old",
            with: [ClipboardSearchResult(item: oldItem, locations: [.history])]
        )
        await waitForMainActorTasks()

        #expect(callbacks.count == 1)
        #expect(callbacks.first?.0 == "new")
        #expect(callbacks.first?.1 == [newItem.id])
    }

    @Test func rejectsStaleErrorsAndCancelRejectsLaterCompletion() async {
        let executor = ControlledSearchExecutor()
        let session = ClipboardSearchSession(debounce: .zero) { request in
            try await executor.search(request)
        }
        var errors: [String] = []
        var resultQueries: [String] = []
        session.onError = { request, _, _ in errors.append(request.query) }
        session.onResults = { request, _, _ in resultQueries.append(request.query) }

        session.submit(ClipboardSearchRequest(query: "first"), revision: 1, mode: .immediate)
        await executor.waitUntilPending("first")
        session.submit(ClipboardSearchRequest(query: "second"), revision: 1, mode: .immediate)
        await executor.waitUntilPending("second")
        await executor.waitUntilCancelled("first")
        await executor.fail("first", with: ControlledSearchError.unavailable)
        session.cancel()
        await executor.succeed("second", with: [])
        await waitForMainActorTasks()

        #expect(errors.isEmpty)
        #expect(resultQueries.isEmpty)
    }

    @Test func immediateAndDebouncedModesUseTheirRequestedTiming() async {
        let recorder = SearchInvocationRecorder()
        let session = ClipboardSearchSession(debounce: .milliseconds(50)) { request in
            await recorder.record(request.query)
            return []
        }

        session.submit(ClipboardSearchRequest(query: "now"), revision: 1, mode: .immediate)
        await recorder.waitForCount(1)
        session.submit(ClipboardSearchRequest(query: "later"), revision: 1, mode: .debounced)
        try? await Task.sleep(for: .milliseconds(5))
        #expect(await recorder.count == 1)
        await recorder.waitForCount(2)
        #expect(await recorder.count == 2)
    }

    @Test func identicalOrdinarySubmissionsCoalesceAndForcedSubmissionsRun() async {
        let recorder = SearchInvocationRecorder()
        let session = ClipboardSearchSession(debounce: .zero) { request in
            await recorder.record(request.query)
            return []
        }
        let request = ClipboardSearchRequest(query: "same")

        session.submit(request, revision: 7, mode: .immediate)
        await recorder.waitForCount(1)
        session.submit(request, revision: 7, mode: .immediate)
        await waitForMainActorTasks()
        #expect(await recorder.count == 1)

        session.submit(request, revision: 7, mode: .forced)
        await recorder.waitForCount(2)
        #expect(await recorder.count == 2)
    }

    private func makeItem(_ text: String) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data(text.utf8),
            searchText: text,
            deviceID: "test"
        )
    }

    private func waitForMainActorTasks() async {
        for _ in 0..<10 {
            await Task.yield()
        }
    }
}
