import Testing
@testable import GlassCore

@Suite struct ScaledSizeTests {
    @Test func downscalesLongestSideToCap() {
        let s = scaledCaptureSize(width: 3024, height: 1964)
        #expect(s.width == 1568)
        #expect(s.height == 1018)
    }

    @Test func portraitUsesHeightAsLongest() {
        let s = scaledCaptureSize(width: 1000, height: 3136)
        #expect(s.height == 1568)
        #expect(s.width == 500)
    }

    @Test func neverUpscales() {
        let s = scaledCaptureSize(width: 800, height: 600)
        #expect(s.width == 800 && s.height == 600)
    }

    @Test func exactlyAtCapUnchanged() {
        let s = scaledCaptureSize(width: 1568, height: 900)
        #expect(s.width == 1568 && s.height == 900)
    }
}
