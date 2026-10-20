import AppKit
import AVFoundation
import CoreGraphics

enum PrivacyPane {
    case screenRecording, microphone

    var url: URL {
        switch self {
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        }
    }
}

@MainActor
final class PermissionsCoordinator {
    func screenRecordingGranted() -> Bool { CGPreflightScreenCaptureAccess() }

    func requestScreenRecording() { _ = CGRequestScreenCaptureAccess() }

    func microphoneStatus() -> AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func openSystemSettings(_ pane: PrivacyPane) {
        NSWorkspace.shared.open(pane.url)
    }
}
