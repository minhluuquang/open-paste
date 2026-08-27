import Foundation

public struct BlobStore: Sendable {
    private let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    public func write(_ data: Data) throws -> String {
        let hash = ContentHasher.sha256Hex(data)
        let fileURL = directory.appendingPathComponent(hash)
        guard !FileManager.default.fileExists(atPath: fileURL.path) else {
            return hash
        }
        try data.write(to: fileURL, options: [.atomic])
        return hash
    }

    public func read(hash: String) throws -> Data {
        guard isValidHash(hash), FileManager.default.fileExists(atPath: fileURL(for: hash).path) else {
            throw BlobStoreError.blobNotFound
        }
        return try Data(contentsOf: fileURL(for: hash))
    }

    private func fileURL(for hash: String) -> URL {
        directory.appendingPathComponent(hash)
    }

    private func isValidHash(_ hash: String) -> Bool {
        hash.count == 64 && hash.allSatisfy(\.isHexDigit)
    }
}

public enum BlobStoreError: Error {
    case blobNotFound
}
