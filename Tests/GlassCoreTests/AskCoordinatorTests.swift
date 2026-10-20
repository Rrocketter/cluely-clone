import Testing
import Foundation
@testable import GlassCore

/// Each `stream` call hands out the next pre-made stream; the test drives its continuation.
final class FakeBackend: ModelBackend, @unchecked Sendable {
    typealias Cont = AsyncThrowingStream<BackendEvent, Error>.Continuation
    private let lock = NSLock()
    private var streams: [AsyncThrowingStream<BackendEvent, Error>] = []
    let conts: [Cont]
    private var _requests: [ModelRequest] = []
    var requests: [ModelRequest] { lock.withLock { _requests } }

    init(streams n: Int) {
        var cs: [Cont] = []
        var ss: [AsyncThrowingStream<BackendEvent, Error>] = []
        for _ in 0..<n {
            var c: Cont!
            let s = AsyncThrowingStream<BackendEvent, Error> { c = $0 }
            ss.append(s); cs.append(c)
        }
        streams = ss
        conts = cs
    }

    func stream(_ r: ModelRequest) -> AsyncThrowingStream<BackendEvent, Error> {
        lock.withLock { _requests.append(r); return streams.removeFirst() }
    }
}

final class SettingsBox: @unchecked Sendable {
    var value: Settings
    init(_ s: Settings) { value = s }
}

func assistantMsg(_ t: String) -> ChatMessage { ChatMessage(role: .assistant, content: [.text(t)]) }

@MainActor
func waitUntil(_ cond: () -> Bool) async {
    for _ in 0..<100_000 where !cond() { await Task.yield() }
}

@MainActor
struct AskCoordinatorTests {
    @Test func deltasAccumulateThenDone() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        #expect(c.state == .idle)
        c.ask([.text("q")], auto: true)
        fake.conts[0].yield(.textDelta("Hel"))
        await waitUntil { c.state == .streaming(text: "Hel", auto: true) }
        #expect(c.state == .streaming(text: "Hel", auto: true))
        fake.conts[0].yield(.textDelta("lo"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("Hello")))
        fake.conts[0].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "Hello", auto: true))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("q")]), assistantMsg("Hello")])
        let req = fake.requests[0]
        #expect(req.system == c.session.system)
        #expect(req.messages == [ChatMessage(role: .user, content: [.text("q")])])
        #expect(req.model == Settings().model)
    }

    @Test func secondAskInterruptsFirst() async {
        let fake = FakeBackend(streams: 2)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("one")])
        fake.conts[0].yield(.textDelta("part"))
        await waitUntil { c.state == .streaming(text: "part", auto: false) }
        let first = c.currentTask
        c.ask([.text("two")])
        #expect(c.state == .interrupted(text: "part"))
        await first?.value
        // a stale first stream yielding late must not touch state or session
        fake.conts[0].yield(.textDelta("late"))
        fake.conts[0].yield(.completed(assistant: assistantMsg("stale")))
        fake.conts[1].yield(.textDelta("B"))
        await waitUntil { c.state == .streaming(text: "B", auto: false) }
        fake.conts[1].yield(.completed(assistant: assistantMsg("B")))
        fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.state == .done(text: "B", auto: false))
        #expect(c.session.messages == [ChatMessage(role: .user, content: [.text("two")]), assistantMsg("B")])
        #expect(fake.requests[1].messages == [ChatMessage(role: .user, content: [.text("two")])])
    }

    @Test func backendErrorFails() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].finish(throwing: BackendError.missingAPIKey)
        await c.currentTask?.value
        #expect(c.state == .failed(BackendError.missingAPIKey.localizedDescription))
        #expect(c.session.messages.isEmpty)
    }

    @Test func urlErrorFails() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        let e = URLError(.notConnectedToInternet)
        fake.conts[0].finish(throwing: e)
        await c.currentTask?.value
        #expect(c.state == .failed(e.localizedDescription))
    }

    @Test func presetChangeStartsNewSession() async {
        var s = Settings()
        s.selectedPreset = .interview
        let box = SettingsBox(s)
        let fake = FakeBackend(streams: 3)
        let c = AskCoordinator(backend: { fake }, settings: { box.value })
        c.ask([.text("a")])
        fake.conts[0].yield(.completed(assistant: assistantMsg("A"))); fake.conts[0].finish()
        await c.currentTask?.value
        c.ask([.text("b")])
        fake.conts[1].yield(.completed(assistant: assistantMsg("B"))); fake.conts[1].finish()
        await c.currentTask?.value
        #expect(c.session.messages.count == 4)
        #expect(fake.requests[1].messages.count == 3)
        let oldSystem = c.session.system

        box.value.selectedPreset = .meeting
        c.ask([.text("c")])
        fake.conts[2].yield(.completed(assistant: assistantMsg("C"))); fake.conts[2].finish()
        await c.currentTask?.value
        #expect(c.session.system != oldSystem)
        #expect(c.session.system == PromptBuilder.system(settings: box.value))
        #expect(c.session.messages.count == 2)
        #expect(fake.requests[2].messages.count == 1)
        #expect(fake.requests[2].system == c.session.system)
    }

    @Test func newSessionResets() async {
        let fake = FakeBackend(streams: 1)
        let c = AskCoordinator(backend: { fake }, settings: { Settings() })
        c.ask([.text("q")])
        fake.conts[0].yield(.textDelta("x"))
        await waitUntil { c.state == .streaming(text: "x", auto: false) }
        let t = c.currentTask
        c.newSession()
        #expect(c.state == .idle)
        await t?.value
        fake.conts[0].yield(.completed(assistant: assistantMsg("x")))
        #expect(c.state == .idle)
        #expect(c.session.messages.isEmpty)
    }
}
