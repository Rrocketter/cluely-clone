# Spike: transcription engine (SpeechAnalyzer vs whisper.cpp)

Task 6, M1 risk spike #3. Question: is Apple's SpeechAnalyzer + SpeechTranscriber (macOS 26) fast and accurate enough for live call transcription, or do we need whisper.cpp?

**Status:** Done (2026-10-19). **Decision: SpeechAnalyzer** with `[.volatileResults, .fastResults]`. whisper.cpp (brew `whisper-cpp` arm64, `ggml-base.en.bin`) was measured with user consent and lost on accuracy and latency. It is not a product dependency.

## Setup

- Machine: Apple Silicon, macOS 26 (Darwin 25.2.0). Toolchain: CommandLineTools, Swift 6.2.3, SDK 26.2.
- Harness: `Spikes/transcribe/`, a standalone SwiftPM executable (tools 6.2, macOS 26, no dependencies).

  ```sh
  DEVELOPER_DIR=/Library/Developer/CommandLineTools swift run -c release \
    --package-path Spikes/transcribe transcribe-spike \
    Spikes/fixtures/interview.wav Spikes/fixtures/interview.txt [--fast] [--tail <s>]
  ```

- Pipeline:
  1. `SpeechTranscriber(locale: en_US, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])`. `--fast` adds `.fastResults`.
  2. `AssetInventory.status` and `assetInstallationRequest(supporting:)`, then `downloadAndInstall()` (timed).
  3. Convert the WAV with `AVAudioConverter` to `SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:)`, which turned out to be 16 kHz mono Int16. Split it into 100 ms chunks.
  4. `SpeechAnalyzer(modules:)`, `prepareToAnalyze(in:)`, `start(inputSequence:)` on an `AsyncStream<AnalyzerInput>`.
  5. Chunk *i* covers audio [0.1·i, 0.1·(i+1)). It is yielded at `feedStart + 0.1·(i+1)`, the moment live capture would have it, with `bufferStartTime` set. Pacing was accurate: the last chunk was fed at 54.707 s against an ideal of 54.700 s.
  6. After the file, the harness feeds 3 s of silence at the same pace (like a call that keeps going), then calls `finalizeAndFinishThroughEndOfInput()`. A final that arrives only because of that call would be flagged "forced". None were.
- **Utterance end** = the audio end of the final result's last word, taken from the `.audioTimeRange` attributes on its runs. The result's `range.end` is about 60 ms later.
- **Final latency** = wall time the final arrived − wall time the chunk containing the utterance end was fed.
- **Volatile latency** = wall time of the first volatile result whose range reaches the utterance end (one-chunk tolerance) − the same feed time.
- **WER**: lowercase, drop apostrophes, turn other punctuation into spaces, then word-level Levenshtein / reference word count (146 words).
- **Authorization / TCC:** none needed. A CLI process ran SpeechAnalyzer with no permission prompt and no blocking. (We supply the audio ourselves; the mic and system-audio TCC prompts belong to capture, Task 5.)

## Fixture

- `Spikes/fixtures/interview.txt`: an 11-sentence mock interviewer passage, 146 words. It has 4 direct questions plus imperative prompts ("Walk me through…", "tell me about…") and the technical terms Kubernetes, horizontal pod autoscaler, PostgreSQL, index, lowest common ancestor, and binary search tree.
- `Spikes/fixtures/interview.wav`: `say -f interview.txt -o interview.wav --data-format=LEI16@16000` with the default system voice. `afinfo` shows 1 ch, 16000 Hz, Int16, 51.6 s.
- **Caveat:** synthetic TTS is the easy case. It has clean, evenly paced speech, no room noise, no codec artifacts, and no crosstalk. A real mic recording of a person reading the same text (and ideally a call-audio capture) is still needed. The user records it in the M1 walkthrough. Treat the WER below as a lower bound.

## Results: SpeechAnalyzer

Two runs per configuration, and they agreed closely. Values are run A / run B.

| Config | WER | Volatile median | Volatile p90 | Final median | Final p90 | Assets |
|---|---|---|---|---|---|---|
| `[.volatileResults]` (as specified) | 4.79 % | 0.828 / 0.824 s | 2.425 / 2.424 s | **2.564 / 2.540 s** | 3.990 / 3.948 s | see below |
| `[.volatileResults, .fastResults]` | 4.79 % | 0.113 / 0.121 s | 0.722 / 0.719 s | **1.043 / 1.060 s** | 1.130 / 1.120 s | see below |
| whisper.cpp base.en (3 s fixed chunks, `whisper-cli`, Metal) | 8.90 % | n/a (no partials) | n/a | ≈ 1.75 s (avg 1.5 s chunk wait + 0.25 s inference) | ≈ 3.3 s (3 s chunk + 0.33 s) | 148 MB model download |

n = 11 finals per run (one per sentence). Every final arrived during live feeding; none were forced by the finalize call.

**Asset notes.** On the very first run, `AssetInventory.status` was `.supported` (not installed) and `assetInstallationRequest` returned a request. `downloadAndInstall()` took **1.1 s**, after which status was `.installed`. That is too fast for a real model download, so the en_US model was probably already on disk system-wide (Dictation/Siri) and only needed registering. On every later run, status was already `.installed`, yet `assetInstallationRequest` *still* returned a non-nil request and `downloadAndInstall()` took about 1.0 s. The app should check `status == .installed` first rather than treating a non-nil request as "download needed". `prepareToAnalyze` took about 0.21–0.23 s.

### Why the default config is slow: result cadence

The volatile-result timestamps show that the analyzer emits results in **batches, about 3.8–3.9 s apart** without `.fastResults` (wall 4.03, 7.83, 11.62, 15.53, …). Each batch covers audio up to about 30 ms before it was emitted. Within a batch, results come per word, all within a few ms. A word therefore waits for the next batch boundary, up to about 3.9 s.

With `.fastResults`, the batches come **about every 0.9–1.0 s** (1.14, 2.03, 3.03, 4.02, …). Finals land about 1 s after the utterance ends, with almost no spread (p90 1.13 s).

Caveat on the volatile number: "first volatile reaching the utterance end" happens to fall near a batch boundary for several sentences, which pulls the median down to 0.12 s. For an arbitrary word, the delay before it first appears is uniform over one cadence period: about 0.5 s on average, about 1.0 s at worst with `.fastResults`, and about 1.9 s average / 3.9 s worst without it.

The "per-volatile" figure the harness also prints (median about 20–35 ms) only measures delay from the end of each batch's audio window. It is not a per-word latency and should not be quoted as one.

### Accuracy notes

The 7 word edits are the same in both configurations:

| Reference | Transcript | Edits | Kind |
|---|---|---|---|
| Kubernetes | Cubernats / Cubernates | 1 | domain term |
| autoscaler | auto scalar | 2 | domain term |
| PostgreSQL | postgr SQL / postgar SQL | 2 | domain term |
| first | 1st | 1 | number formatting |
| two | 2 | 1 | number formatting |

"binary search tree", "lowest common ancestor", "horizontal pod", and "index" were all correct. Excluding the number-formatting edits (which normalization would absorb), the WER is about 3.4 %. The domain-term misses matter for an interview copilot.

Follow-up for the real implementation: feed a contextual vocabulary through `AnalysisContext` (for example, terms from the job description). This spike has not verified whether that helps.

Default config also punctuated two sentences as questions that are not ("…horizontal pod auto scalar?", "Now a quick coding question?"). `.fastResults` did not. This matters for auto mode, which keys off a trailing `?`. The opener-word rule in the spec covers both cases anyway.

### Full transcript (`.fastResults`, run A)

> Thanks for joining us today, and feel free to think out loud as you answer. Let's start with a quick systems question. How would you deploy a stateless web service on Cubernates so that it scales with traffic? Walk me through the pieces you would configure, like the deployment, the service, and the horizontal pod auto scalar. Next, suppose the service store's orders in postgar SQL, and the queries are getting slow. What would you check 1st and when would you add an index? Now a quick coding question. Can you explain how to find the lowest common ancestor of 2 nodes in a binary search tree? I'm looking for the time complexity and how it compares to a general binary tree. Finally, tell me about a production incident you debugged and what you changed afterwards. How did you make sure the same problem would not happen again?

Default config (`[.volatileResults]`) differs only as follows: "Cubernats", "postgr SQL", "auto scalar?", "Now a quick coding question?".

## The bar (from the spec / plan)

- Latency: **median final < 1.5 s** after the utterance ends, and **volatile < 0.7 s**.
- Accuracy: pick SpeechAnalyzer unless its WER is clearly worse. whisper.cpp wins only if SpeechAnalyzer's WER is **more than 5 points worse** than whisper's.

## Provisional verdict (SpeechAnalyzer alone)

- **As specified (`[.volatileResults]` only): fails the latency bar.** Final median is about 2.55 s (p90 about 3.97 s) and volatile median about 0.83 s, both because of the ~3.9 s result cadence.
- **With `.fastResults` added: meets the latency bar.** Final median is about 1.05 s (p90 about 1.13 s), under 1.5 s. Volatile median is about 0.12 s and p90 about 0.72 s, measured as specified. Measured per arbitrary word, volatile delay is about 0.5 s on average and up to about 1 s, which is borderline against 0.7 s at the tail but fine for perceived responsiveness. Accuracy did not change: 4.79 % WER on clean TTS.
- Recommendation going in: use SpeechAnalyzer with `reportingOptions: [.volatileResults, .fastResults]` and `attributeOptions: [.audioTimeRange]`. Final selection waits on (a) the whisper.cpp comparison (WER rule: whisper wins only if it is more than 5 points better) and (b) a real-mic recording. TTS flatters every engine.
- No TCC prompt is needed for SpeechAnalyzer itself.

## whisper.cpp results

- 18 chunks of 3 s each. Per-chunk inference took a median of 0.25 s (p90 0.33 s) on the M3 Pro. Live final latency is the time spent waiting for the chunk to fill plus inference, so a median of about 1.75 s, and it gives no volatile partials.
- WER was 8.90 %, almost twice SpeechAnalyzer's 4.79 %. Errors included "Kuber needs", "Postgres QL", "horizontal pod Scaler", words split at chunk boundaries ("binary. tree", "to to"), and an invented line at the end ("It's going to happen again.").
- A single pass over the whole file was worse. It silently **dropped about a third of the passage**, and took 14.9 s wall time including model load.
- Making whisper usable live would mean VAD, overlapping chunks and dedup logic, plus an extra dependency.

## Decision

**SpeechAnalyzer.** It is more accurate on this fixture (4.8 % vs 8.9 % WER), faster (final median 1.05 s vs about 1.75 s), streams partials, and needs no dependency or model download. whisper.cpp can stay installed for comparison or be removed with `brew uninstall whisper-cpp`; the app does not use it.

## Pending

- [ ] Real-mic recording of `interview.txt`, as a sanity check during the M1 walkthrough. TTS flatters every engine.
