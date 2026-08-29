import Testing
import Foundation
@testable import OpenPasteCore

struct ContentHasherTests {
    @Test func sha256HexMatchesKnownVector() {
        let hash = ContentHasher.sha256Hex(Data("hello".utf8))

        #expect(hash == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    }
}
