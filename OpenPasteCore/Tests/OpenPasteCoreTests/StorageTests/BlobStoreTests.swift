import Foundation
import Testing

@testable import OpenPasteCore

struct BlobStoreTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func storesAndReadsOneBlobBySHA256Address() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try BlobStore(directory: directory)
        let data = Data("hello".utf8)
        let expectedHash = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

        let firstHash = try store.write(data)
        let secondHash = try store.write(data)

        #expect(firstHash == expectedHash)
        #expect(secondHash == expectedHash)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [expectedHash])
        #expect(try store.read(hash: expectedHash) == data)
    }

    @Test func rejectsMissingAndPathTraversalAddresses() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let blobDirectory = root.appendingPathComponent("blobs", isDirectory: true)
        let sentinel = root.appendingPathComponent("sentinel")
        try Data("outside".utf8).write(to: sentinel)
        let store = try BlobStore(directory: blobDirectory)

        #expect(throws: BlobStoreError.blobNotFound.self) {
            try store.read(hash: String(repeating: "0", count: 64))
        }
        #expect(throws: BlobStoreError.blobNotFound.self) {
            try store.read(hash: "../sentinel")
        }
        #expect(try Data(contentsOf: sentinel) == Data("outside".utf8))
    }
}
