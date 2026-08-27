import Foundation
import Testing

@testable import OpenPasteCore

struct BlobStoreTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func writesAndReadsData() throws {
        let store = try BlobStore(directory: try temporaryDirectory())
        let data = Data("clipboard payload".utf8)

        let hash = try store.write(data)

    #expect(hash == ContentHasher.sha256Hex(data))
    #expect(try store.read(hash: hash) == data)
    }

    @Test func deduplicatesIdenticalData() throws {
        let directory = try temporaryDirectory()
        let store = try BlobStore(directory: directory)
        let data = Data("duplicate".utf8)

        let firstHash = try store.write(data)
        let blobURL = directory.appendingPathComponent(firstHash)
        let originalModificationDate = try FileManager.default.attributesOfItem(atPath: blobURL.path)[.modificationDate] as! Date
        let secondHash = try store.write(data)

    #expect(firstHash == secondHash)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
    #expect(try FileManager.default.attributesOfItem(atPath: blobURL.path)[.modificationDate] as! Date == originalModificationDate)
    }

    @Test func rejectsInvalidOrMissingHashes() throws {
        let store = try BlobStore(directory: try temporaryDirectory())

    #expect(throws: BlobStoreError.blobNotFound.self) {
        try store.read(hash: String(repeating: "0", count: 64))
    }
    #expect(throws: BlobStoreError.blobNotFound.self) {
        try store.read(hash: "../invalid")
    }
    }
}
