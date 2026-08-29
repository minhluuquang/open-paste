import Foundation
import OpenPasteCore
import Testing

@testable import OpenPaste

private struct SearchExecutionKey: Hashable, Sendable {
    let query: String
    let submission: Int
}

private actor ControlledSearchExecutor {
    private var nextSubmissionByQuery: [String: Int] = [:]
    private var continuations: [
        SearchExecutionKey: CheckedContinuation<[ClipboardSearchResult], any Error>
    ] = [:]
    private var pendingWaiters: [SearchExecutionKey: CheckedContinuation<Void, Never>] = [:]

    func search(_ request: ClipboardSearchRequest) async throws -> [ClipboardSearchResult] {
        let submission = (nextSubmissionByQuery[request.query] ?? 0) + 1
        nextSubmissionByQuery[request.query] = submission
        let key = SearchExecutionKey(query: request.query, submission: submission)
        return try await withCheckedThrowingContinuation { continuation in
            continuations[key] = continuation
            pendingWaiters.removeValue(forKey: key)?.resume()
        }
    }

    func waitUntilPending(_ key: SearchExecutionKey) async {
        guard continuations[key] == nil else { return }
        await withCheckedContinuation { continuation in
            pendingWaiters[key] = continuation
        }
    }

    func succeed(_ key: SearchExecutionKey, with results: [ClipboardSearchResult]) {
        continuations.removeValue(forKey: key)?.resume(returning: results)
    }

    func fail(_ key: SearchExecutionKey, with error: any Error) {
        continuations.removeValue(forKey: key)?.resume(throwing: error)
    }
}

private actor SearchInvocationGate {
    private var startedQueries = Set<String>()
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    func search(_ request: ClipboardSearchRequest) -> [ClipboardSearchResult] {
        startedQueries.insert(request.query)
        waiters.removeValue(forKey: request.query)?.resume()
        return []
    }

    func waitUntilStarted(_ query: String) async {
        guard !startedQueries.contains(query) else { return }
        await withCheckedContinuation { continuation in
            waiters[query] = continuation
        }
    }

    func hasStarted(_ query: String) -> Bool {
        startedQueries.contains(query)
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
        var publishedResults: [(String, UInt64, [UUID])] = []
        session.onResults = { request, revision, results in
            publishedResults.append((request.query, revision, results.map(\.item.id)))
        }
        let oldItem = makeItem("old")
        let newItem = makeItem("new")
        let oldKey = SearchExecutionKey(query: "old", submission: 1)
        let newKey = SearchExecutionKey(query: "new", submission: 1)

        session.submit(ClipboardSearchRequest(query: "old"), revision: 1, mode: .immediate)
        await executor.waitUntilPending(oldKey)
        session.submit(ClipboardSearchRequest(query: "new"), revision: 2, mode: .immediate)
        await executor.waitUntilPending(newKey)
        await executor.succeed(
            newKey,
            with: [ClipboardSearchResult(item: newItem, locations: [.history])]
        )
        await session.waitForCompletion()
        await executor.succeed(
            oldKey,
            with: [ClipboardSearchResult(item: oldItem, locations: [.history])]
        )
        await Task.yield()

        #expect(publishedResults.count == 1)
        #expect(publishedResults.first?.0 == "new")
        #expect(publishedResults.first?.1 == 2)
        #expect(publishedResults.first?.2 == [newItem.id])
    }

    @Test func cancelSuppressesLaterResultsAndErrors() async {
        let executor = ControlledSearchExecutor()
        let session = ClipboardSearchSession(debounce: .zero) { request in
            try await executor.search(request)
        }
        var publishedResultQueries: [String] = []
        var publishedErrorQueries: [String] = []
        session.onResults = { request, _, _ in publishedResultQueries.append(request.query) }
        session.onError = { request, _, _ in publishedErrorQueries.append(request.query) }
        let resultKey = SearchExecutionKey(query: "result", submission: 1)
        let errorKey = SearchExecutionKey(query: "error", submission: 1)

        session.submit(ClipboardSearchRequest(query: "result"), revision: 1, mode: .immediate)
        await executor.waitUntilPending(resultKey)
        session.cancel()
        await executor.succeed(resultKey, with: [])
        await Task.yield()

        session.submit(ClipboardSearchRequest(query: "error"), revision: 2, mode: .immediate)
        await executor.waitUntilPending(errorKey)
        session.cancel()
        await executor.fail(errorKey, with: ControlledSearchError.unavailable)
        await Task.yield()

        #expect(publishedResultQueries.isEmpty)
        #expect(publishedErrorQueries.isEmpty)
    }

    @Test func immediateAndDebouncedModesUseTheirRequestedTiming() async {
        let gate = SearchInvocationGate()
        let session = ClipboardSearchSession(debounce: .milliseconds(50)) { request in
            await gate.search(request)
        }
        var publishedQueries: [String] = []
        session.onResults = { request, _, _ in publishedQueries.append(request.query) }

        session.submit(ClipboardSearchRequest(query: "now"), revision: 1, mode: .immediate)
        await gate.waitUntilStarted("now")
        await session.waitForCompletion()

        session.submit(ClipboardSearchRequest(query: "later"), revision: 2, mode: .debounced)
        try? await Task.sleep(for: .milliseconds(5))
        #expect(await !gate.hasStarted("later"))
        await gate.waitUntilStarted("later")
        await session.waitForCompletion()

        #expect(publishedQueries == ["now", "later"])
    }

    @Test func forcedSubmissionRefreshesIdenticalRequest() async {
        let executor = ControlledSearchExecutor()
        let session = ClipboardSearchSession(debounce: .zero) { request in
            try await executor.search(request)
        }
        let request = ClipboardSearchRequest(query: "same")
        let firstItem = makeItem("first")
        let refreshedItem = makeItem("refreshed")
        var publications: [(UInt64, [UUID])] = []
        session.onResults = { _, revision, results in
            publications.append((revision, results.map(\.item.id)))
        }
        let firstKey = SearchExecutionKey(query: "same", submission: 1)
        let forcedKey = SearchExecutionKey(query: "same", submission: 2)

        session.submit(request, revision: 7, mode: .immediate)
        await executor.waitUntilPending(firstKey)
        await executor.succeed(
            firstKey,
            with: [ClipboardSearchResult(item: firstItem, locations: [.history])]
        )
        await session.waitForCompletion()

        session.submit(request, revision: 7, mode: .forced)
        await executor.waitUntilPending(forcedKey)
        await executor.succeed(
            forcedKey,
            with: [ClipboardSearchResult(item: refreshedItem, locations: [.history])]
        )
        await session.waitForCompletion()

        #expect(publications.count == 2)
        #expect(publications[0].0 == 7)
        #expect(publications[0].1 == [firstItem.id])
        #expect(publications[1].0 == 7)
        #expect(publications[1].1 == [refreshedItem.id])
    }

    private func makeItem(_ text: String) -> ClipboardItem {
        ClipboardItem(
            contentType: .text,
            contentData: Data(text.utf8),
            searchText: text,
            deviceID: "test"
        )
    }
}
