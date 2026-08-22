import Testing
@testable import OpenPasteCore

struct AppExclusionListTests {
    @Test func excludedBundleIDIsBlocked() {
        var list = AppExclusionList()
        list.add("com.apple.Passwords")
        #expect(list.isExcluded("com.apple.Passwords"))
        #expect(!list.isExcluded("com.apple.Safari"))
    }

    @Test func nilBundleIDIsNotExcluded() {
        let list = AppExclusionList()
        #expect(!list.isExcluded(nil))
    }

    @Test func removeUnblocksApp() {
        var list = AppExclusionList()
        list.add("com.test.App")
        list.remove("com.test.App")
        #expect(!list.isExcluded("com.test.App"))
    }
}
