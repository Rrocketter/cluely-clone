import AVFoundation
import GlassCore

/// One engine per speaker, fed by `AudioCaptureService.onBuffer`.
/// `append` is called on the capture queue and must be thread-safe; `onSegment` may fire on any thread.
protocol TranscriptionEngine: AnyObject {
    var onSegment: ((TranscriptSegment) -> Void)? { get set }
    func start(speaker: Speaker) async throws
    func append(_ buffer: AVAudioPCMBuffer)
    func stop() async
}
