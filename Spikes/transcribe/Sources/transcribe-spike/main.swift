// transcribe-spike: feed a WAV to SpeechAnalyzer + SpeechTranscriber at real-time pace
// in 100 ms chunks, measure volatile/final latency and WER against a reference text.
//
// Usage: transcribe-spike <wav> <reference.txt> [--fast] [--tail <seconds>]
//   --fast        also enable the .fastResults reporting option
//   --tail <s>    seconds of silence fed after the file, at real-time pace (default 3)

import AVFoundation
import CoreMedia
import Foundation
import Speech

// MARK: - Args

var args = Array(CommandLine.arguments.dropFirst())
var useFast = false
var tailSeconds = 3.0
if let i = args.firstIndex(of: "--fast") { useFast = true; args.remove(at: i) }
if let i = args.firstIndex(of: "--tail"), i + 1 < args.count {
    tailSeconds = Double(args[i + 1]) ?? tailSeconds
    args.removeSubrange(i...(i + 1))
}
guard args.count == 2 else {
    FileHandle.standardError.write("usage: transcribe-spike <wav> <reference.txt> [--fast] [--tail <s>]\n".data(using: .utf8)!)
    exit(2)
}
let wavURL = URL(fileURLWithPath: args[0])
let referenceText = try String(contentsOf: URL(fileURLWithPath: args[1]), encoding: .utf8)

let chunkSeconds = 0.1
let clock = ContinuousClock()
let processStart = clock.now
func secondsSince(_ t: ContinuousClock.Instant) -> Double {
    let d = clock.now - t
    return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
}
func log(_ s: String) { print(String(format: "[%7.3f] ", secondsSince(processStart)) + s) }

// MARK: - Transcriber + assets

guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
    log("FATAL: en-US not supported by SpeechTranscriber on this device")
    exit(1)
}
log("locale: \(locale.identifier)")

let reporting: Set<SpeechTranscriber.ReportingOption> = useFast ? [.volatileResults, .fastResults] : [.volatileResults]
let transcriber = SpeechTranscriber(
    locale: locale,
    transcriptionOptions: [],
    reportingOptions: reporting,
    attributeOptions: [.audioTimeRange]
)
log("reportingOptions: \(useFast ? "[.volatileResults, .fastResults]" : "[.volatileResults]")")

let statusBefore = await AssetInventory.status(forModules: [transcriber])
log("asset status before: \(statusBefore)")
var assetNote = "already installed (status \(statusBefore)); no download"
if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
    log("assetInstallationRequest returned a request (status before: \(statusBefore)); starting downloadAndInstall()")
    let t = clock.now
    try await request.downloadAndInstall()
    let took = secondsSince(t)
    assetNote = String(format: "installation request returned (status before: %@); downloadAndInstall took %.1f s", "\(statusBefore)", took)
    log(assetNote)
} else {
    log("no asset installation request needed")
}
log("asset status after: \(await AssetInventory.status(forModules: [transcriber]))")

guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
    log("FATAL: no bestAvailableAudioFormat")
    exit(1)
}
log("analyzer format: \(analyzerFormat)")

// MARK: - Load + convert audio

let file = try AVAudioFile(forReading: wavURL)
let srcFormat = file.processingFormat
let srcFrames = AVAudioFrameCount(file.length)
guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: srcFrames) else { fatalError("alloc src") }
try file.read(into: srcBuffer)
log(String(format: "input: %@, %d frames (%.2f s)", "\(srcFormat)", Int(srcBuffer.frameLength), Double(srcBuffer.frameLength) / srcFormat.sampleRate))

guard let converter = AVAudioConverter(from: srcFormat, to: analyzerFormat) else { fatalError("no converter") }
let ratio = analyzerFormat.sampleRate / srcFormat.sampleRate
let dstCapacity = AVAudioFrameCount(Double(srcBuffer.frameLength) * ratio) + 4096
guard let converted = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: dstCapacity) else { fatalError("alloc dst") }
var fed = false
var convError: NSError?
let convStatus = converter.convert(to: converted, error: &convError) { _, outStatus in
    if fed { outStatus.pointee = .endOfStream; return nil }
    fed = true
    outStatus.pointee = .haveData
    return srcBuffer
}
guard convStatus != .error else { fatalError("convert failed: \(String(describing: convError))") }
let rate = analyzerFormat.sampleRate
log(String(format: "converted: %d frames (%.2f s)", Int(converted.frameLength), Double(converted.frameLength) / rate))

// Slice into 100 ms chunks (+ trailing silence chunks).
let framesPerChunk = AVAudioFrameCount((rate * chunkSeconds).rounded())
let bytesPerFrame = Int(analyzerFormat.streamDescription.pointee.mBytesPerFrame)

func makeChunk(from source: AVAudioPCMBuffer?, offset: AVAudioFrameCount, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
    let chunk = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: framesPerChunk)!
    chunk.frameLength = frames
    let dst = UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList)
    for b in 0..<dst.count {
        guard let dptr = dst[b].mData else { continue }
        if let source {
            let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
            memcpy(dptr, src[b].mData! + Int(offset) * bytesPerFrame, Int(frames) * bytesPerFrame)
        } else {
            memset(dptr, 0, Int(frames) * bytesPerFrame)
        }
        dst[b].mDataByteSize = UInt32(Int(frames) * bytesPerFrame)
    }
    return chunk
}

var chunks: [AVAudioPCMBuffer] = []
var off: AVAudioFrameCount = 0
while off < converted.frameLength {
    let n = min(framesPerChunk, converted.frameLength - off)
    chunks.append(makeChunk(from: converted, offset: off, frames: n))
    off += n
}
let speechChunkCount = chunks.count
for _ in 0..<Int((tailSeconds / chunkSeconds).rounded()) {
    chunks.append(makeChunk(from: nil, offset: 0, frames: framesPerChunk))
}
log("chunks: \(speechChunkCount) audio + \(chunks.count - speechChunkCount) silence, \(framesPerChunk) frames each")

// MARK: - Recording

struct Event {
    let wall: Double          // seconds since feed start
    let isFinal: Bool
    let start: Double         // audio seconds
    let end: Double
    let speechEnd: Double?    // end of the last word, from .audioTimeRange attributes
    let text: String
    var utteranceEnd: Double { speechEnd ?? end }
}

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [Event] = []
    private var _feedWall: [Double] = []
    func add(_ e: Event) { lock.lock(); _events.append(e); lock.unlock() }
    func fed(_ w: Double) { lock.lock(); _feedWall.append(w); lock.unlock() }
    var events: [Event] { lock.lock(); defer { lock.unlock() }; return _events }
    var feedWall: [Double] { lock.lock(); defer { lock.unlock() }; return _feedWall }
}
let recorder = Recorder()

// MARK: - Run analyzer

let (inputStream, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
let analyzer = SpeechAnalyzer(modules: [transcriber])
let prepT = clock.now
try await analyzer.prepareToAnalyze(in: analyzerFormat)
log(String(format: "prepareToAnalyze took %.3f s", secondsSince(prepT)))

let feedStart = clock.now
let resultsTask = Task {
  do {
    for try await r in transcriber.results {
        let wall = secondsSince(feedStart)
        let text = String(r.text.characters)
        var speechEnd: Double?
        for run in r.text.runs {
            if let tr = run.audioTimeRange, !r.text[run.range].characters.allSatisfy(\.isWhitespace) {
                speechEnd = max(speechEnd ?? 0, tr.end.seconds)
            }
        }
        let e = Event(wall: wall, isFinal: r.isFinal,
                      start: r.range.start.seconds, end: r.range.end.seconds, speechEnd: speechEnd, text: text)
        recorder.add(e)
        print(String(format: "  %@ wall=%7.3f audio=[%6.2f, %6.2f] lastWordEnd=%6.2f %@",
                     e.isFinal ? "FINAL   " : "volatile", e.wall, e.start, e.end, speechEnd ?? -1, text))
    }
  } catch {
    log("ERROR: results stream threw: \(error)")
  }
}

try await analyzer.start(inputSequence: inputStream)

// Real-time pacing: chunk i covers audio [i*0.1, (i+1)*0.1) and, like live capture,
// becomes available at feedStart + (i+1)*0.1.
for (i, chunk) in chunks.enumerated() {
    let due = feedStart + .milliseconds(Int64((Double(i + 1) * chunkSeconds * 1000).rounded()))
    try await clock.sleep(until: due)
    let startTime = CMTime(value: CMTimeValue(Int64(i) * Int64(framesPerChunk)), timescale: CMTimeScale(rate))
    inputContinuation.yield(AnalyzerInput(buffer: chunk, bufferStartTime: startTime))
    recorder.fed(secondsSince(feedStart))
}
inputContinuation.finish()
let finalizeWall = secondsSince(feedStart)
log(String(format: "all chunks fed at wall=%.3f; calling finalizeAndFinishThroughEndOfInput()", finalizeWall))
try await analyzer.finalizeAndFinishThroughEndOfInput()
await resultsTask.value
log("analysis finished")

// MARK: - Metrics

let events = recorder.events
let feedWall = recorder.feedWall

func chunkIndex(containing audioEnd: Double) -> Int {
    let idx = Int((audioEnd / chunkSeconds - 1e-6).rounded(.up)) - 1
    return max(0, min(feedWall.count - 1, idx))
}
func percentile(_ xs: [Double], _ p: Double) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted()
    let rank = max(1, Int((p * Double(s.count)).rounded(.up)))
    return s[min(s.count, rank) - 1]
}
func median(_ xs: [Double]) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted(); let n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
}

let finals = events.filter { $0.isFinal && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
let volatiles = events.filter { !$0.isFinal && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }

struct Row { let final: Event; let finalLatency: Double; let volatileLatency: Double?; let forced: Bool }
var rows: [Row] = []
for f in finals {
    // Utterance end = audio end of the final's last word (not the result range end, which
    // runs on through trailing silence to the next segment's start).
    let u = f.utteranceEnd
    let fedAt = feedWall[chunkIndex(containing: u)]
    // First volatile result whose last word reaches this utterance end (one-chunk tolerance,
    // since volatile and final word timings can differ slightly).
    let v = volatiles.first { $0.start < u && $0.utteranceEnd >= u - chunkSeconds }
    rows.append(Row(final: f, finalLatency: f.wall - fedAt,
                    volatileLatency: v.map { $0.wall - fedAt },
                    forced: f.wall >= finalizeWall))
}
// Every volatile result, vs. the chunk containing its own end.
let perVolatile = volatiles.map { $0.wall - feedWall[chunkIndex(containing: $0.utteranceEnd)] }

print("\n===== PER-FINAL LATENCY =====")
for r in rows {
    print(String(format: "last word end %6.2f (range end %6.2f)  final %+6.3f s  volatile %@%@  \"%@\"",
                 r.final.utteranceEnd, r.final.end, r.finalLatency,
                 r.volatileLatency.map { String(format: "%+6.3f s", $0) } ?? "   n/a  ",
                 r.forced ? "  [after finalize call]" : "",
                 String(r.final.text.prefix(60))))
}

// WER
func normalize(_ s: String) -> [String] {
    let lowered = s.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
    let cleaned = String(lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
    return cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
}
func wordEdits(_ ref: [String], _ hyp: [String]) -> Int {
    if ref.isEmpty { return hyp.count }
    var prev = Array(0...hyp.count)
    for i in 1...ref.count {
        var cur = [i] + Array(repeating: 0, count: hyp.count)
        if !hyp.isEmpty {
            for j in 1...hyp.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1))
            }
        }
        prev = cur
    }
    return prev[hyp.count]
}

let transcript = finals.sorted { $0.start < $1.start }.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
let refWords = normalize(referenceText)
let hypWords = normalize(transcript)
let edits = wordEdits(refWords, hypWords)
let wer = Double(edits) / Double(refWords.count)

let finalLat = rows.map(\.finalLatency)
let finalLatNatural = rows.filter { !$0.forced }.map(\.finalLatency)
let volLat = rows.compactMap(\.volatileLatency)

print("\n===== TRANSCRIPT (finals) =====")
print(transcript)
print("\n===== METRICS =====")
print("engine:            SpeechAnalyzer + SpeechTranscriber (\(locale.identifier))")
print("reporting options: \(useFast ? "[.volatileResults, .fastResults]" : "[.volatileResults]")")
print("assets:            \(assetNote)")
print(String(format: "audio:             %.2f s speech + %.1f s silence tail, %d x 100 ms chunks", Double(converted.frameLength) / rate, tailSeconds, chunks.count))
print("results:           \(finals.count) final, \(volatiles.count) volatile (non-empty)")
print(String(format: "WER:               %.2f%% (%d edits / %d ref words; hyp %d words)", wer * 100, edits, refWords.count, hypWords.count))
print(String(format: "final latency:     median %.3f s, p90 %.3f s (n=%d, all finals, vs. last-word end)", median(finalLat), percentile(finalLat, 0.9), finalLat.count))
print(String(format: "final latency:     median %.3f s, p90 %.3f s (n=%d, excluding finals forced by finalize call)", median(finalLatNatural), percentile(finalLatNatural, 0.9), finalLatNatural.count))
print(String(format: "volatile latency:  median %.3f s, p90 %.3f s (n=%d, first volatile covering each final's end)", median(volLat), percentile(volLat, 0.9), volLat.count))
print(String(format: "per-volatile lat.: median %.3f s, p90 %.3f s (n=%d, every volatile vs. its own end)", median(perVolatile), percentile(perVolatile, 0.9), perVolatile.count))
print(String(format: "feed pacing:       last chunk fed at %.3f s (ideal %.3f s)", feedWall.last ?? .nan, Double(chunks.count) * chunkSeconds))
