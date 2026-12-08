import Foundation
import Testing
@testable import FoldrCore

struct FolderNavigationTests {
    private func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

    @Test func followsTheRequestedPicturesJourney() {
        var navigation = FolderNavigation()
        navigation.visit(folder("/Users/demo"))
        #expect(navigation.canGoBack && !navigation.canGoForward)
        #expect(navigation.back()?.path == "/Users")
        navigation.visit(folder("/Users/demo/Pictures"))
        #expect(!navigation.canGoForward)
        navigation.visit(folder("/Users/demo/Pictures/Test Images"))
        #expect(!navigation.canGoForward)
        #expect(navigation.back()?.path == "/Users/demo/Pictures")
        #expect(navigation.canGoForward)
        #expect(navigation.forward()?.path == "/Users/demo/Pictures/Test Images")
        #expect(!navigation.canGoForward)
        #expect(navigation.back()?.path == "/Users/demo/Pictures")
        #expect(navigation.back()?.path == "/Users/demo")
        #expect(navigation.forward()?.path == "/Users/demo/Pictures")
        #expect(navigation.forward()?.path == "/Users/demo/Pictures/Test Images")
    }
    @Test func backUsesTheParentEvenAfterJumpingToAnUnrelatedLocation() {
        var navigation = FolderNavigation()
        navigation.visit(folder("/Volumes/Server/Share"))
        navigation.visit(folder("/Users/demo/Pictures/Test Images"))
        #expect(navigation.back()?.path == "/Users/demo/Pictures")
        #expect(navigation.forward()?.path == "/Users/demo/Pictures/Test Images")
    }
    @Test func refreshPreservesForwardButANewBranchClearsIt() {
        var navigation = FolderNavigation()
        navigation.visit(folder("/Users/demo/Pictures/Test Images"))
        _ = navigation.back()
        navigation.visit(folder("/Users/demo/Pictures/"))
        #expect(navigation.canGoForward)
        #expect(navigation.forward()?.path == "/Users/demo/Pictures/Test Images")
        _ = navigation.back()
        navigation.visit(folder("/Users/demo/Pictures/Other Photos"))
        #expect(!navigation.canGoForward && navigation.forward() == nil)
        #expect(navigation.back()?.path == "/Users/demo/Pictures")
        #expect(navigation.forward()?.path == "/Users/demo/Pictures/Other Photos")
    }
    @Test func rootStopsBackWithoutLosingTheReturnPath() {
        var navigation = FolderNavigation()
        #expect(!navigation.canGoBack && !navigation.canGoForward)
        #expect(navigation.back() == nil && navigation.forward() == nil)
        navigation.visit(folder("/Users/demo"))
        #expect(navigation.back()?.path == "/Users")
        #expect(navigation.back()?.path == "/")
        #expect(!navigation.canGoBack && navigation.canGoForward)
        #expect(navigation.back() == nil)
        #expect(navigation.forward()?.path == "/Users")
        #expect(navigation.forward()?.path == "/Users/demo")
        #expect(!navigation.canGoForward)
    }
}
