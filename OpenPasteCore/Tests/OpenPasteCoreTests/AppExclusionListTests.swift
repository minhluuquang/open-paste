import Testing
@testable import OpenPasteCore

struct AppExclusionListTests {
    @Test func matchesOnlyExplicitBundleIDs() {
        var list = AppExclusionList()
        list.add("com.apple.Passwords")

        #expect(list.isExcluded("com.apple.Passwords"))
        #expect(!list.isExcluded("com.apple.Safari"))
        #expect(!list.isExcluded(nil))
    }
}
