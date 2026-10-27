import AVFoundation
import Foundation
import Observation
import ScreenCaptureKit
import GlassCore

extension AudioSource {
    var speaker: Speaker {
        switch self {
        case .them: return .them
        case .me: return .me
        }
    }
}

/// Owns live listening: permissions, model assets, capture, one engine per speaker, and the
/// rolling `transcript`. Segments are applied on the main actor, in arrival order.
@MainActor @Observable
final class ListenController {
    enum Phase: Equatable { case idle, starting, listening, stopping }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhaseChanged?() } }
    }
    /// Rolling transcript (30 min retention). Read `transcript.window(lastMinutes:now:)` for prompts.
    private(set) var transcript = TranscriptBuffer(mergeGap: 1.5, retention: 1800)
    /// Listening without the mic (denied): only "them" is transcribed.
    private(set) var micOff = false
    /// 0...1 while the speech model downloads, else nil.
    private(set) var downloadProgress: Double?

    var isActive: Bool { phase != .idle }
    var hasTranscript: Bool { !transcript.lines.isEmpty }

    /// Called on the main actor whenever `phase` changes.
    @ObservationIgnored var onPhaseChanged: (() -> Void)?
    /// Called on the main actor after each segment is applied to `transcript`.
    @ObservationIgnored var onSegmentApplied: ((TranscriptSegment) -> Void)?
    /// Screen Recording (needed for system audio) is missing or was refused.
    @ObservationIgnored var onNeedsScreenRecording: (() -> Void)?
    /// Show a problem card (never focusing).
    @ObservationIgnored var onCard: ((StatusCard) -> Void)?
    /// Listening is starting (show the overlay without focus).
    @ObservationIgnored var onWillStart: (() -> Void)?

    @ObservationIgnored private let permissions: PermissionsCoordinator
    @ObservationIgnored private let debugText: Bool
    @ObservationIgnored private var capture: AudioCaptureService?
    @ObservationIgnored private var engines: [Speaker: SpeechAnalyzerEngine] = [:]
    @ObservationIgnored private var startTask: Task<Void, Never>?
    /// Bumped on each start so late callbacks from an old run are ignored.
    @ObservationIgnored private var generation = 0

    init(permissions: PermissionsCoordinator, debugText: Bool = false) {
        self.permissions = permissions
        self.debugText = debugText
    }

    // MARK: Public API

    func toggle() {
        switch phase {
        case .idle: start()
        case .starting, .listening: stop()
        case .stopping: break
        }
    }

    func start() {
        guard phase == .idle else { return }
        guard permissions.screenRecordingGranted() else {
            Log.listen.error("listen: screen recording not granted")
            onNeedsScreenRecording?()
            return
        }
        generation += 1
        phase = .starting
        micOff = false
        downloadProgress = nil
        onWillStart?()
        Log.listen.info("listen starting")
        let gen = generation
        startTask = Task { await self.run(gen) }
    }

    func stop() {
        guard phase == .starting || phase == .listening else { return }
        phase = .stopping
        downloadProgress = nil
        let pending = startTask
        pending?.cancel()
        startTask = nil
        Task {
            await pending?.value
            await self.teardown()
            // Finals from the engines' finalize were queued on main before teardown returned;
            // drop whatever volatile text never became final once they have landed.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.transcript.dropVolatiles() }
            }
            self.phase = .idle
            self.micOff = false
            Log.listen.info("listen stopped")
        }
    }

    /// Drops the transcript (New session).
    func clearTranscript() {
        transcript = TranscriptBuffer(mergeGap: 1.5, retention: 1800)
    }

    func openMicSettings() {
        permissions.openSystemSettings(.microphone)
    }

    // MARK: Start

    private func run(_ gen: Int) async {
        var withMic: Bool
        switch permissions.microphoneStatus() {
        case .authorized: withMic = true
        case .notDetermined: withMic = await permissions.requestMicrophone()
        default: withMic = false
        }
        if !withMic { Log.listen.error("microphone not granted; listening to their side only") }
        guard !Task.isCancelled else { return }

        do {
            try await SpeechAnalyzerEngine.ensureAssets { p in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard self.generation == gen, self.phase == .starting else { return }
                        self.downloadProgress = p
                    }
                }
            }
        } catch {
            downloadProgress = nil
            guard !Task.isCancelled else { return }
            fail(gen, title: "Speech model unavailable", error: error)
            return
        }
        downloadProgress = nil
        guard !Task.isCancelled else { return }

        let speakers: [Speaker] = withMic ? [.them, .me] : [.them]
        do {
            for speaker in speakers {
                let engine = SpeechAnalyzerEngine()
                engine.logText = debugText
                engine.onSegment = { [weak self] segment in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.apply(segment, gen: gen) }
                    }
                }
                engine.onError = { [weak self] error in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self?.fail(gen, title: "Transcription stopped", error: error, hint: "Toggle Listen to restart.")
                        }
                    }
                }
                engines[speaker] = engine
                try await engine.start(speaker: speaker)
                guard !Task.isCancelled else { return }
            }

            let capture = AudioCaptureService()
            let routes = engines // immutable snapshot for the capture queue
            capture.onBuffer = { source, buffer in routes[source.speaker]?.append(buffer) }
            capture.onStop = { [weak self] error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.fail(gen, title: "Listening stopped", error: error, hint: "Toggle Listen to restart.")
                    }
                }
            }
            self.capture = capture
            try await capture.start(captureMicrophone: withMic)
        } catch {
            guard !Task.isCancelled else { return }
            let ns = error as NSError
            if ns.domain == SCStreamErrorDomain, ns.code == SCStreamError.Code.userDeclined.rawValue {
                Log.listen.error("listen: capture declined by TCC")
                await teardown()
                phase = .idle
                onNeedsScreenRecording?()
                return
            }
            fail(gen, title: "Couldn't start listening", error: error)
            return
        }
        guard !Task.isCancelled, generation == gen else { return }
        phase = .listening
        micOff = !withMic
        Log.listen.info("listening (mic: \(withMic, privacy: .public))")
    }

    private func teardown() async {
        if let capture {
            self.capture = nil
            await capture.stop()
        }
        let running = engines
        engines = [:]
        for engine in running.values { await engine.stop() }
    }

    // MARK: Segments and failures

    private func apply(_ segment: TranscriptSegment, gen: Int) {
        guard gen == generation else { return }
        transcript.apply(segment)
        onSegmentApplied?(segment)
    }

    private func fail(_ gen: Int, title: String, error: Error, hint: String? = nil) {
        guard gen == generation, phase == .starting || phase == .listening else { return }
        Log.listen.error("\(title, privacy: .public): \(error.localizedDescription, privacy: .public)")
        let message = [error.localizedDescription, hint].compactMap { $0 }.joined(separator: " ")
        onCard?(StatusCard(title: title, message: message))
        stop()
    }
}
