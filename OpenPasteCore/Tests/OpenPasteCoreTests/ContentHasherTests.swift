import Testing
import Foundation
@testable import OpenPasteCore

struct ContentHasherTests {
    @Test func sha256ProducesConsistentHex() {
        let data = Data("hello".utf8)
        let hash1 = ContentHasher.sha256Hex(data)
        let hash2 = ContentHasher.sha256Hex(data)
        #expect(hash1 == hash2)
        #expect(hash1.count == 64)
    }

    @Test func differentDataProducesDifferentHashes() {
        let hash1 = ContentHasher.sha256Hex(Data("hello".utf8))
        let hash2 = ContentHasher.sha256Hex(Data("world".utf8))
        #expect(hash1 != hash2)
    }
}
