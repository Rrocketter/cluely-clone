import AppKit
import GlassCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            menuBar = MenuBarController()
            Log.app.info("Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) launched")
            if ProcessInfo.processInfo.arguments.contains("--debug-show-panel") {
                menuBar?.toggleTestPanel()
            }
            if ProcessInfo.processInfo.arguments.contains("--debug-audio-probe") {
                menuBar?.runAudioProbe()
            }
        }
    }
}
