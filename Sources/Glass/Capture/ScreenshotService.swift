import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import GlassCore

struct ScreenshotError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class ScreenshotService {
    /// Captures the display containing `point` (AppKit screen coordinates; falls back to the main
    /// display), excluding Glass's own windows, as a JPEG (longest side <= 1568 px, quality 0.8).
    func captureJPEG(displayContaining point: CGPoint) async throws -> Data {
        let (displayID, pixelW, pixelH) = try await MainActor.run { () throws -> (UInt32?, Int, Int) in
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main ?? NSScreen.screens.first else {
                throw ScreenshotError(message: "No display found.")
            }
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let scale = screen.backingScaleFactor
            return (id, Int(screen.frame.width * scale), Int(screen.frame.height * scale))
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenshotError(message: "Couldn't match the display under the overlay to a capturable display.")
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let ours = content.applications.filter { $0.processID == pid }
        let filter = SCContentFilter(display: display, excludingApplications: ours, exceptingWindows: [])

        let size = scaledCaptureSize(width: pixelW, height: pixelH)
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        config.showsCursor = false

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let data = try Self.jpeg(image, quality: 0.8)
        Log.app.info("screenshot \(image.width)x\(image.height) px, \(data.count) bytes")
        return data
    }

    static func jpeg(_ image: CGImage, quality: Double) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ScreenshotError(message: "Could not create the JPEG encoder.")
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ScreenshotError(message: "Could not encode the screenshot.")
        }
        return out as Data
    }
}
