import Foundation
import OpenPasteCore

/// Debounces clipboard search, cancels superseded work, and rejects stale completions.
@MainActor
final class ClipboardSearchSession {
    enum SubmissionMode: Equatable {
        case immediate
        case debounced
        case forced
    }

    var onResults: ((ClipboardSearchRequest, UInt64, [ClipboardSearchResult]) -> Void)?
    var onError: ((ClipboardSearchRequest, UInt64, any Error) -> Void)?

    private struct Submission: Equatable {
        let request: ClipboardSearchRequest
        let revision: UInt64
    }

    private let debounce: Duration
    private let search: @Sendable (ClipboardSearchRequest) async throws -> [ClipboardSearchResult]
    private var task: Task<Void, Never>?
    private var generation = 0
    private var currentSubmission: Submission?
    private var lastOrdinarySubmission: Submission?

    init(
        debounce: Duration = .milliseconds(150),
        search: @escaping @Sendable (ClipboardSearchRequest) async throws -> [ClipboardSearchResult]
    ) {
        self.debounce = debounce
        self.search = search
    }

    func submit(
        _ request: ClipboardSearchRequest,
        revision: UInt64,
        mode: SubmissionMode
    ) {
        let submission = Submission(request: request, revision: revision)
        if mode != .forced, lastOrdinarySubmission == submission {
            return
        }
        if mode != .forced {
            lastOrdinarySubmission = submission
        }

        generation += 1
        let submittedGeneration = generation
        currentSubmission = submission
        task?.cancel()
        task = Task { [weak self, search, debounce] in
            do {
                if mode == .debounced, debounce > .zero {
                    try await Task.sleep(for: debounce)
                }
                let results = try await search(request)
                guard let self,
                      submittedGeneration == generation,
                      currentSubmission == submission else { return }
                onResults?(request, revision, results)
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      submittedGeneration == generation,
                      currentSubmission == submission else { return }
                onError?(request, revision, error)
            }
        }
    }

    func waitForCompletion() async {
        await task?.value
    }

    func cancel() {
        generation += 1
        currentSubmission = nil
        lastOrdinarySubmission = nil
        task?.cancel()
        task = nil
    }
}
