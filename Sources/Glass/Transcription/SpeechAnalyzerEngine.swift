import AVFoundation
import CoreMedia
import Foundation
import Speech
import GlassCore

enum TranscriptionError: LocalizedError {
    case unsupportedLocale
    case noAudioFormat
    case endedUnexpectedly
    case stalled

    var errorDescription: String? {
        switch self {
        case .unsupportedLocale: return "On-device speech recognition isn't available for this language on this Mac."
        case .noAudioFormat: return "The speech recognizer didn't offer an audio format."
        case .endedUnexpectedly: return "The speech recognizer stopped on its own."
        case .stalled: return "The speech recognizer stopped keeping up with the audio."
        }
    }
}

/// SpeechAnalyzer + SpeechTranscriber (on-device, streaming). Setup follows the Task 6 spike
/// (docs/superpowers/spikes/transcription.md): `[.volatileResults, .fastResults]`, the analyzer's
/// preferred format, contiguous sample-count timestamps.
final class SpeechAnalyzerEngine: TranscriptionEngine, @unchecked Sendable {
    var onSegment: ((TranscriptSegment) -> Void)?
    /// The results stream failed; the engine is dead.
    var onError: ((Error) -> Void)?
    /// Log recognized text publicly (only behind `--debug-listen`).
    var logText = false

    private let lock = NSLock()
    // Guarded by `lock` (touched from the capture queue and the results task).
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private var timeline = AudioTimeline()
    private var framesFed: Int64 = 0
    private var dropped = 0
    private var consecutiveDrops = 0
    /// `onError` fired once already for this run.
    private var reportedFailure = false

    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var speaker: Speaker = .them

    /// Up to ~10 s of capture buffers wait for the analyzer; beyond that new audio is dropped
    /// rather than growing memory without bound.
    private static let maxQueuedBuffers = 500
    /// This many drops in a row (~6 s of audio) means the analyzer has stalled.
    private static let stallDrops = 300

    // MARK: Model

    /// English: the user's English variant if the transcriber supports it, else en-US.
    static func locale() async -> Locale? {
        let current = Locale.current
        if current.language.languageCode == .english,
           let l = await SpeechTranscriber.supportedLocale(equivalentTo: current) {
            return l
        }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
    }

    private static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [],
                          reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    /// Makes sure the speech model is installed. Calls `progress` (0...1, any thread) only while a
    /// real download runs (the first report comes after 0.5 s, so a quick registration doesn't flash a card).
    static func ensureAssets(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let locale = await locale() else { throw TranscriptionError.unsupportedLocale }
        let module = makeTranscriber(locale: locale)
        let status = await AssetInventory.status(forModules: [module])
        Log.listen.info("speech assets (\(locale.identifier, privacy: .public)): \(String(describing: status), privacy: .public)")
        switch status {
        case .installed: return
        case .unsupported: throw TranscriptionError.unsupportedLocale
        default: break
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        let poll = Task {
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { poll.cancel() }
        let started = Date()
        try await request.downloadAndInstall()
        Log.listen.info("speech assets installed in \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public) s")
    }

    // MARK: TranscriptionEngine

    func start(speaker: Speaker) async throws {
        guard let locale = await Self.locale() else { throw TranscriptionError.unsupportedLocale }
        let transcriber = Self.makeTranscriber(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriptionError.noAudioFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(Self.maxQueuedBuffers))

        self.speaker = speaker
        self.analyzer = analyzer
        lock.withLock {
            self.analyzerFormat = format
            self.continuation = continuation
            self.timeline = AudioTimeline()
            self.framesFed = 0
            self.converter = nil
            self.converterInput = nil
            self.dropped = 0
            self.consecutiveDrops = 0
            self.reportedFailure = false
        }
        resultsTask = Task.detached { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.handle(result)
                }
                // The stream ended. Fine after stop(); otherwise the engine died quietly.
                if let self, self.lock.withLock({ self.continuation != nil }) {
                    Log.listen.error("\(speaker.rawValue, privacy: .public) results ended unexpectedly")
                    self.reportFailure(TranscriptionError.endedUnexpectedly)
                }
            } catch is CancellationError {
            } catch {
                Log.listen.error("\(speaker.rawValue, privacy: .public) results failed: \(error.localizedDescription, privacy: .public)")
                self?.reportFailure(error)
            }
        }
        try await analyzer.start(inputSequence: stream)
        Log.listen.info("\(speaker.rawValue, privacy: .public) engine started (\(locale.identifier, privacy: .public), \(format.sampleRate, privacy: .public) Hz)")
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation, let format = analyzerFormat, buffer.frameLength > 0,
              let converted = convert(buffer, to: format) else { return }
        let start = CMTime(value: framesFed, timescale: CMTimeScale(format.sampleRate))
        switch continuation.yield(AnalyzerInput(buffer: converted, bufferStartTime: start)) {
        case .enqueued:
            consecutiveDrops = 0
            framesFed += Int64(converted.frameLength)
            timeline.append(duration: Double(converted.frameLength) / format.sampleRate, receivedAt: Date())
        case .dropped:
            dropped += 1
            consecutiveDrops += 1
            if dropped == 1 || dropped % 100 == 0 {
                Log.listen.error("\(self.speaker.rawValue, privacy: .public) analyzer behind; dropped \(self.dropped, privacy: .public) buffers")
            }
            if consecutiveDrops == Self.stallDrops {
                Log.listen.error("\(self.speaker.rawValue, privacy: .public) analyzer stalled (\(Self.stallDrops, privacy: .public) drops in a row)")
                reportFailureLocked(TranscriptionError.stalled)
            }
        case .terminated:
            break
        @unknown default:
            break
        }
    }

    func stop() async {
        let (continuation, analyzer, task) = lock.withLock { () -> (AsyncStream<AnalyzerInput>.Continuation?, SpeechAnalyzer?, Task<Void, Never>?) in
            let c = self.continuation
            self.continuation = nil
            self.analyzerFormat = nil
            return (c, self.analyzer, self.resultsTask)
        }
        self.analyzer = nil
        self.resultsTask = nil
        continuation?.finish()
        guard let analyzer else { return }
        // Finalize pending words, but never hang the stop: cancel after 2 s.
        let finalize = Task { _ = try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        if !(await Self.wait(finalize, seconds: 2)) {
            Log.listen.error("\(self.speaker.rawValue, privacy: .public) finalize timed out; cancelling")
            await analyzer.cancelAndFinishNow()
        }
        if let task, !(await Self.wait(task, seconds: 1)) { task.cancel() }
        Log.listen.info("\(self.speaker.rawValue, privacy: .public) engine stopped")
    }

    // MARK: Private

    private func reportFailure(_ error: Error) {
        lock.withLock { reportFailureLocked(error) }
    }

    /// Fires `onError` at most once per run, and never after stop() (caller holds `lock`).
    private func reportFailureLocked(_ error: Error) {
        guard continuation != nil, !reportedFailure else { return }
        reportedFailure = true
        onError?(error)
    }

    private func handle(_ result: SpeechTranscriber.Result) {
        let text = String(result.text.characters)
        let (segment, now): (TranscriptSegment, Date) = lock.withLock {
            let fallbackEnd = timeline.audioEnd
            let s = result.range.start.seconds
            let e = result.range.end.seconds
            let start = s.isFinite ? s : fallbackEnd
            let end = e.isFinite ? e : fallbackEnd
            return (timeline.segment(speaker: speaker, text: text, isFinal: result.isFinal,
                                     audioStart: start, audioEnd: end), Date())
        }
        if result.isFinal {
            let lag = now.timeIntervalSince(segment.end)
            Log.listen.info("final \(self.speaker.rawValue, privacy: .public): \(text.count, privacy: .public) chars, \(lag, format: .fixed(precision: 2), privacy: .public) s after audio end")
        }
        if logText {
            Log.listen.info("\(result.isFinal ? "FINAL" : "volatile", privacy: .public) \(self.speaker.rawValue, privacy: .public): \(text, privacy: .public)")
        }
        onSegment?(segment)
    }

    /// Converts a capture buffer to the analyzer's format (caller holds `lock`).
    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converterInput != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converterInput = buffer.format
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied { outStatus.pointee = .noDataNow; return nil }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        if status == .error {
            Log.listen.error("convert failed: \(error?.localizedDescription ?? "?", privacy: .public)")
            return nil
        }
        return output.frameLength > 0 ? output : nil
    }

    /// True if `task` finished within `seconds`.
    private static func wait(_ task: Task<Void, Never>, seconds: Double) async -> Bool {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            Task { await task.value; if once.claim() { c.resume(returning: true) } }
            Task { try? await Task.sleep(for: .seconds(seconds)); if once.claim() { c.resume(returning: false) } }
        }
    }
}
