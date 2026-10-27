import AVFoundation
import CoreMedia
import ScreenCaptureKit

enum AudioSource: Sendable { case them, me }

enum AudioCaptureError: Error { case noDisplay }

/// One SCStream delivering system audio (`.them`) and microphone (`.me`),
/// each converted to 16 kHz mono Float32.
final class AudioCaptureService: NSObject, SCStreamOutput, SCStreamDelegate {
    var onBuffer: ((AudioSource, AVAudioPCMBuffer) -> Void)?
    /// The stream stopped on its own (permission revoked, display gone, …). Any thread.
    var onStop: ((Error) -> Void)?

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "glass.audio.capture")
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var converters: [AudioSource: (AVAudioConverter, AVAudioFormat)] = [:]

    func start() async throws { try await start(captureMicrophone: true) }

    func start(captureMicrophone: Bool) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw AudioCaptureError.noDisplay }
        let ownApps = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = captureMicrophone
        config.sampleRate = 48_000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        if captureMicrophone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        // Frames are dropped: no .screen output is registered.
        try await stream.startCapture()
        self.stream = stream
        Log.audio.info("capture started (mic: \(captureMicrophone, privacy: .public))")
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        queue.sync { converters.removeAll() }
        Log.audio.info("capture stopped")
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        let source: AudioSource
        switch type {
        case .audio: source = .them
        case .microphone: source = .me
        default: return
        }
        guard sampleBuffer.isValid, let converted = convert(sampleBuffer, source: source) else { return }
        onBuffer?(source, converted)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.audio.error("stream stopped with error: \(error.localizedDescription, privacy: .public)")
        onStop?(error)
    }

    // MARK: Conversion (runs on `queue`)

    private func convert(_ sampleBuffer: CMSampleBuffer, source: AudioSource) -> AVAudioPCMBuffer? {
        guard let desc = sampleBuffer.formatDescription,
              var asbd = desc.audioStreamBasicDescription,
              sampleBuffer.numSamples > 0,
              let inFormat = AVAudioFormat(streamDescription: &asbd),
              let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(sampleBuffer.numSamples))
        else { return nil }
        input.frameLength = input.frameCapacity
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(sampleBuffer.numSamples), into: input.mutableAudioBufferList)
        guard status == noErr else {
            Log.audio.error("copy PCM failed: \(status, privacy: .public)")
            return nil
        }

        let converter: AVAudioConverter
        if let entry = converters[source], entry.1 == inFormat {
            converter = entry.0
        } else {
            guard let c = AVAudioConverter(from: inFormat, to: targetFormat) else { return nil }
            converters[source] = (c, inFormat)
            converter = c
        }
        let ratio = targetFormat.sampleRate / inFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let result = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied { outStatus.pointee = .noDataNow; return nil }
            supplied = true
            outStatus.pointee = .haveData
            return input
        }
        if result == .error {
            Log.audio.error("convert failed: \(error?.localizedDescription ?? "?", privacy: .public)")
            return nil
        }
        return output.frameLength > 0 ? output : nil
    }
}
