import Foundation

// Only the event loop mutates a rehearsal. Each reconnect starts with a new instance.
final class Rehearsal {
    private let show: Show
    private let socket: RuntimeSocket
    private let audio: AudioCapture
    private var session: Session
    private var playback: Playback
    private var output: Output
    private var timing = Timing()
    private var paused: Bool
    private var finished = false

    private var options: Options { show.options }
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(show: Show, socket: RuntimeSocket, paused: Bool) throws {
        self.show = show
        self.socket = socket
        self.paused = paused
        let options = show.options
        audio = AudioCapture(sample: show.sample)
        output = Output(options: options)
        session = try Session(
            deck: show.deck, mode: options.mic ? "mic" : "text",
            metrics: options.mic && (!options.auto || options.transcript), transcript: options.transcript)
        playback = Playback(document: show.deck.id, slides: session.slides, allowTerminal: options.allowTerminal)
    }

    func run(console: Console) async throws {
        let inputs = Inputs(console: console)
        try await inputs.start(socket: socket, options: options)
        defer {
            audio.stop()
            inputs.stop()
            output.finish(timing: timing, samples: audio.samples)
        }
        try await enter(currentIndex())
        if options.auto && !paused { playback.control.arm(now: now) }
        output.start(paused: paused, focusTarget: playback.focusTarget)
        inputs.listenForCommands(options: options)

        for try await event in inputs.queue.events {
            switch event {
            case .stop: return
            case .position(let position, let time):
                guard time >= playback.lastRead else { continue }
                if position.id == show.deck.id && !position.playing { return }
                guard !paused else { continue }
                let index = try playback.visibleIndex(position)
                if index != session.index { try await enter(index) }
            case .audio(let data, let source):
                guard !paused && inputs.hotkey?.isBlocked != true else { continue }
                try await audio.send(data, source: source, to: socket)
            case .line(let text):
                try await handleLine(text, hotkey: inputs.hotkey)
            case .message(let response):
                if paused { continue }
                try await handleResponse(response, inputs: inputs)
                if finished { return }
            }
        }
    }

    private func currentIndex() throws -> Int {
        options.keynote ? try playback.currentIndex() : session.index
    }

    private func enter(_ index: Int, reset: Bool = false) async throws {
        output.endLine()
        if session.visit > 0 {
            if options.auto && !reset {
                playback.control.observe(session.slides[index].number, now: now)
                if !playback.control.armed { print("Manual navigation · auto disarmed · /arm to rearm") }
            }
            let eligible =
                !reset && session.ready && index == session.index + 1
                && session.current.context.text.split(whereSeparator: \.isWhitespace).count >= 3
            timing.change(at: now, eligible: eligible, visit: session.visit)
        }
        let visit = session.enter(index)
        output.slide(visit)
        try await socket.send(visit)
    }

    private func handleLine(_ text: String, hotkey: PauseKey?) async throws {
        output.endLine()
        switch text {
        case "/pause" where !paused:
            playback.control.disarm()
            paused = true
            audio.stop()
            try await socket.send(session.pauseMessage)
            print("Paused · /resume to start a fresh visit")
        case "/resume" where paused, "/arm" where options.auto:
            hotkey?.reset()
            if text == "/arm" { playback.control.arm(now: now) }
            paused = false
            try await enter(currentIndex(), reset: true)
        case "/next", "/back":
            guard !paused, !options.keynote else { return }
            let index = session.index + (text == "/next" ? 1 : -1)
            if session.slides.indices.contains(index) { try await enter(index) }
        default:
            if !paused && !options.mic && !text.isEmpty && !text.hasPrefix("/") {
                try await socket.send(session.transcriptMessage(text))
            }
        }
    }

    private func handleResponse(_ response: Response, inputs: Inputs) async throws {
        switch response.type {
        case "transcript":
            output.render(response, in: session)
        case "assessment":
            output.render(response, in: session)
            if response.connection == session.connection { timing.record(response, at: now) }
        case "ready":
            guard !session.ready else { return }
            _ = session.accept(response, samples: audio.samples)
            guard session.ready else { return }
            if options.mic { try audio.start(queue: inputs.queue) }
            output.ready()
        case "decision":
            guard session.accept(response, samples: audio.samples), let next = session.next else {
                timing.discard()
                return
            }
            try await handleCue(response, next: next, hotkey: inputs.hotkey)
        default: break
        }
    }

    private func handleCue(_ response: Response, next: Slide, hotkey: PauseKey?) async throws {
        output.endLine()
        let index = try currentIndex()
        guard index == session.index else {
            try await enter(index)
            return
        }
        guard options.auto, hotkey?.isBlocked == false, let offset = response.offset,
            playback.control.request(next: next.number, audioLag: audio.samples - offset, now: now)
        else {
            timing.cue(at: now)
            print("→ Suggested · slide \(next.number) \(terminalText(next.title)) · advance manually")
            output.explain(response, in: session)
            return
        }
        try await advance(to: next.number, response: response)
    }

    private func advance(to next: Int, response: Response) async throws {
        switch try await playback.advance(from: session.current.number, next: next) {
        case .unfocused:
            print("Hold · Bring \(playback.focusTarget) forward and repeat the ending. The old cue was discarded.")
            output.explain(response, in: session)
            try await enter(session.index, reset: true)
        case .moved(let index):
            try await enter(index)
        case .stopped:
            print("Keynote playback stopped.")
            finished = true
        case .confirmed(let index):
            print("Automatic advance confirmed · slide \(next)")
            output.explain(response, in: session)
            if show.stopAfterAdvance { finished = true } else { try await enter(index) }
        }
    }
}
