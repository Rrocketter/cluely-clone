// swift-tools-version: 6.2
// Spike: SpeechAnalyzer/SpeechTranscriber latency + WER on a fixture WAV (Task 6).
import PackageDescription

let package = Package(
    name: "transcribe-spike",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "transcribe-spike",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
