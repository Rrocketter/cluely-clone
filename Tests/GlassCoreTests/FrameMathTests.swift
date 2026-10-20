import Testing
import CoreGraphics
@testable import GlassCore

struct FrameMathTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func insideUnchanged() {
        let f = CGRect(x: 100, y: 100, width: 300, height: 200)
        #expect(clampedFrame(f, visibleFrames: [screen]) == f)
    }

    @Test func missingScreenMovesToFirst() {
        let f = CGRect(x: 5000, y: 100, width: 300, height: 200)
        let r = clampedFrame(f, visibleFrames: [screen])
        #expect(r.size == f.size)
        #expect(screen.contains(r))
    }

    @Test func oversizedShrinks() {
        let r = clampedFrame(CGRect(x: 0, y: 0, width: 3000, height: 2000), visibleFrames: [screen])
        #expect(r == screen)
    }

    @Test func partiallyOffRightShifts() {
        let r = clampedFrame(CGRect(x: 800, y: 100, width: 300, height: 200), visibleFrames: [screen])
        #expect(r == CGRect(x: 700, y: 100, width: 300, height: 200))
    }
}
