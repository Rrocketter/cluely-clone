import CoreGraphics

/// Returns `frame` adjusted so it lies fully inside one of `visibleFrames`.
/// Picks the visible frame with the largest intersection (else the first),
/// shrinks to fit, then shifts inside.
public func clampedFrame(_ frame: CGRect, visibleFrames: [CGRect]) -> CGRect {
    guard let first = visibleFrames.first else { return frame }
    var target = first
    var best: CGFloat = 0
    for vf in visibleFrames {
        let i = vf.intersection(frame)
        let area = i.isNull ? 0 : i.width * i.height
        if area > best {
            best = area
            target = vf
        }
    }
    let w = min(frame.width, target.width)
    let h = min(frame.height, target.height)
    let x = min(max(frame.minX, target.minX), target.maxX - w)
    let y = min(max(frame.minY, target.minY), target.maxY - h)
    return CGRect(x: x, y: y, width: w, height: h)
}
