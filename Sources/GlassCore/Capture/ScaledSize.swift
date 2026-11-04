/// Pixel size to capture at: the display's pixel size, scaled down (never up) so the
/// longest side is at most `maxSide`. Each side is at least 1.
public func scaledCaptureSize(width: Int, height: Int, maxSide: Int = 1568) -> (width: Int, height: Int) {
    let w = max(width, 1), h = max(height, 1)
    let longest = max(w, h)
    guard longest > maxSide else { return (w, h) }
    let f = Double(maxSide) / Double(longest)
    return (max(1, Int((Double(w) * f).rounded())), max(1, Int((Double(h) * f).rounded())))
}
