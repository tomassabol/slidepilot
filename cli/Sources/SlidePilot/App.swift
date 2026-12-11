import AVFoundation
import AppKit
import Foundation

private let help = """
    SlidePilot · voice-controlled Keynote
      slidepilot doctor
      slidepilot inspect [--script FILE | --notes FILE]
      slidepilot present --auto --no-builds [--remote] [--notes FILE] [--transcript] [--allow-terminal]
      slidepilot demo [--remote]
      slidepilot probe --pcm FILE [--remote]
      slidepilot rehearse [--script FILE | --sample | --notes FILE] [--mic] [--remote] [--transcript]

    --transcript shows recognized words and cue evidence in terminal scrollback.
    --allow-terminal also permits automatic advances while Apple Terminal has focus.
    Default source is the front Keynote presentation. Enter spoken lines in text mode.
    --remote uses the deployed AgentCore runtime. Otherwise connect to localhost.
    --mic sends audio and slide context to AWS. Use /pause and /resume during breaks.
    Commands: /next and /back for scripts, /quit to stop. Keynote follows manual clicks.
    """

struct Options {
    let command: String
    var notes: String?
    var script: String?
    var pcm: String?
    var remote = false
    var transcript = false
    var mic = false
    var sample = false
    var auto = false
    var noBuilds = false
    var allowTerminal = false
    var keynote: Bool { !sample && script == nil }

    init(_ args: [String]) throws {
        command = args.first ?? "help"
        var rest = args.dropFirst()
        while let arg = rest.popFirst() {
            switch arg {
            case "--script" where command == "inspect" || command == "rehearse":
                guard let path = rest.popFirst(), script == nil else { throw Failure(help) }
                script = path
            case "--notes" where ["inspect", "present", "rehearse"].contains(command):
                guard let path = rest.popFirst() else { throw Failure(help) }
                notes = path
            case "--pcm" where ["probe", "present", "rehearse"].contains(command):
                guard let path = rest.popFirst() else { throw Failure(help) }
                pcm = path
                mic = true
            case "--auto" where command == "present": auto = true
            case "--no-builds" where command == "present": noBuilds = true
            case "--allow-terminal" where command == "present": allowTerminal = true
            case "--remote": remote = true
            case "--sample" where command == "rehearse": sample = true
            case "--transcript" where command == "rehearse" || command == "present": transcript = true
            case "--mic" where command == "rehearse": mic = true
            default: throw Failure(help)
            }
        }
        if remote && !["doctor", "present", "probe", "demo", "rehearse"].contains(command) { throw Failure(help) }
        if command == "present" {
            guard auto && noBuilds else {
                throw Failure("Automatic playback requires --auto --no-builds on a deck without builds.")
            }
            mic = true
        }
        if (sample && script != nil) || (!keynote && notes != nil) { throw Failure(help) }
    }

    func deck() throws -> Deck {
        if let script { return try Deck.script(String(contentsOfFile: script, encoding: .utf8)) }
        if sample { return .demo }
        let deck = try Keynote.read(Deck.self)
        guard let notes else { return deck }
        return try deck.overlay(Deck.script(String(contentsOfFile: notes, encoding: .utf8)))
    }
}

private enum Event {
    case line(String)
    case message(Response)
    case position(Position, Double)
    case audio(Data, Int)
    case stop
}

private func send<T: Encodable>(_ value: T, on socket: URLSessionWebSocketTask) async throws {
    let data = try JSONEncoder().encode(value)
    guard data.count < 65536 else { throw Failure("Slide context too large for a single frame.") }
    try await socket.send(.string(String(decoding: data, as: UTF8.self)))
}

private func receive(_ socket: URLSessionWebSocketTask) async throws -> Response {
    guard case .string(let json) = try await socket.receive() else { throw Failure("Expected a JSON response.") }
    return try JSONDecoder().decode(Response.self, from: Data(json.utf8))
}

private struct Pause: Encodable {
    let type = "pause"
    let connection: String
    let visit: Int
}

private struct Transcript: Encodable {
    let type = "text"
    let connection: String
    let visit: Int
    let text: String
}

private func demo(_ socket: URLSessionWebSocketTask) async throws {
    var session = try Session(deck: .demo, mode: "text")
    for i in session.slides.indices {
        let slide = session.enter(i)
        print("Slide \(i+1) · \(slide.current.title)")
        try await send(slide, on: socket)
        _ = session.accept(try await receive(socket), samples: 0)
        guard session.ready else { throw Failure("Runtime did not acknowledge the slide.") }
        guard let next = slide.next else {
            print("Final slide · hold")
            break
        }
        print("  Speech · \(slide.current.text)")
        try await send(
            Transcript(
                connection: session.connection, visit: session.visit,
                text: slide.current.text), on: socket)
        guard session.accept(try await receive(socket), samples: 0) else { throw Failure("Expected a cue.") }
        print("  → Suggested · \(next.title)  (simulated click)")
    }
}

private func loadPCM(_ path: String) throws -> Data {
    let audio = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
    guard (32000...960000).contains(audio.count), audio.count.isMultiple(of: 2) else {
        throw Failure("Expected 1–30 seconds of raw audio.")
    }
    return audio
}

private func play(_ audio: Data, sendChunk: (Data) async throws -> Void) async throws {
    let start = ContinuousClock.now
    for i in stride(from: 0, to: audio.count, by: 3200) {
        try Task.checkCancellation()
        var chunk = audio.subdata(in: i..<min(i + 3200, audio.count))
        chunk.append(Data(count: 3200 - chunk.count))
        try await sendChunk(chunk)
        try await Task.sleep(until: start.advanced(by: .milliseconds((i + 3200) / 32)), clock: .continuous)
    }
}

private func probe(_ socket: URLSessionWebSocketTask, pcm: String?) async throws {
    guard let pcm else { throw Failure("Use probe --pcm FILE with 16 kHz mono signed PCM.") }
    let audio = try loadPCM(pcm)
    var session = try Session(deck: .demo, mode: "mic")
    try await send(session.enter(0), on: socket)
    _ = session.accept(try await receive(socket), samples: 0)
    guard session.ready else { throw Failure("Runtime did not acknowledge the probe.") }
    print("Audio stream ready · sending sample")
    let started = ProcessInfo.processInfo.systemUptime
    let reader = Task {
        let response = try await receive(socket)
        return (response, ProcessInfo.processInfo.systemUptime - started)
    }
    defer { reader.cancel() }
    try await play(audio) { try await socket.send(.data($0)) }
    let timer = Task {
        try await Task.sleep(for: .seconds(5))
        socket.cancel(with: .goingAway, reason: Data("No decision for sample within deadline.".utf8))
    }
    defer { timer.cancel() }
    let (response, elapsed) = try await reader.value
    let sent = min(((audio.count + 3199) / 3200) * 1600, (Int(elapsed * 10) + 1) * 1600)
    guard session.accept(response, samples: sent)
    else { throw Failure("Unexpected probe response.") }
    print("PASS · Transcribe and Bedrock returned an advance cue for the sample.")
}

private func prepare(_ options: Options) async throws -> Deck {
    let deck = try options.deck()
    if let required = ProcessInfo.processInfo.environment["SLIDEPILOT_TEST_DOCUMENT"], deck.id != required {
        throw Failure("Unexpected test document.")
    }
    if options.mic && options.pcm == nil {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Failure("Allow microphone access in System Settings → Privacy & Security.")
        }
    }
    if options.keynote {
        print("Waiting for Keynote playback · start the selected show · Ctrl-C to cancel")
        while true {
            let position = try Keynote.read(Position.self)
            guard position.id == deck.id else { throw Failure("Active deck changed.") }
            if position.playing { break }
            try await Task.sleep(for: .milliseconds(500))
        }
    }
    return deck
}

private func rehearse(
    _ options: Options, deck: Deck, socket: URLSessionWebSocketTask,
    console: Console, reconnect: Bool
) async throws {
    let audio = try options.pcm.map(loadPCM)
    var playback: Task<Void, Never>?
    var session = try Session(
        deck: deck, mode: options.mic ? "mic" : "text",
        metrics: options.mic && (!options.auto || options.transcript),
        transcript: options.transcript)
    var live = LiveTranscript()
    func writeLive(_ output: String) {
        guard !output.isEmpty else { return }
        print(output, terminator: "")
        fflush(stdout)
    }
    func explainCue(_ response: Response) {
        guard options.transcript, let evidence = response.evidence else { return }
        let marked = session.slides[session.index].context.marked
        if let why = evidence.explanation(marked: marked) { print("  \(why)") }
        print(options.mic ? "  Bedrock confirmed the current thought was complete." : "  Local text match.")
    }
    let (events, queue) = AsyncThrowingStream<Event, Error>.makeStream(bufferingPolicy: .bufferingOldest(24))
    let microphone = Microphone()
    var recording = false
    var samples = 0

    let hotkey =
        try options.auto
        ? await MainActor.run {
            try PauseKey { queue.yield(.line("/pause")) }
        } : nil
    var control = AutoControl()
    var paused = reconnect
    var generation = 0
    var timing = Timing()
    var lastRead = 0.0
    let reader = Task {
        do {
            while !Task.isCancelled {
                let response = try await receive(socket)
                queue.yield(.message(response))
            }
        } catch { queue.finish(throwing: error) }
    }
    let watch = Task.detached {
        guard options.keynote else { return }
        do {
            while !Task.isCancelled {
                let position = try Keynote.read(Position.self)
                queue.yield(.position(position, ProcessInfo.processInfo.systemUptime))
                try await Task.sleep(for: .milliseconds(350))
            }
        } catch { queue.finish(throwing: error) }
    }
    defer {
        if recording && audio == nil { microphone.stop() }
        queue.finish()
        console.detach()
        playback?.cancel()
        reader.cancel()
        watch.cancel()
        writeLive(live.endLine())
        if !options.auto {
            print(timing.summary)
            if options.mic { print(String(format: "Audio sent · %.1f s", Double(samples) / 16000)) }
        }
    }
    func enter(_ i: Int, reset: Bool = false) async throws {
        writeLive(live.endLine())
        if session.visit > 0 {
            if options.auto && !reset {
                control.observe(session.slides[i].number, now: ProcessInfo.processInfo.systemUptime)
                if !control.armed { print("Manual navigation · auto disarmed · /arm to rearm") }
            }
            let old = session.slides[session.index].context
            let eligible =
                !reset && session.ready && i == session.index + 1
                && old.text.split(whereSeparator: { $0.isWhitespace }).count >= 3
            timing.change(at: ProcessInfo.processInfo.systemUptime, eligible: eligible, visit: session.visit)
        }
        let slide = session.enter(i)
        print("Slide \(slide.current.number) · \(slide.current.title.isEmpty ? "Untitled" : slide.current.title)")
        if slide.next == nil {
            print("Final slide · hold")
        } else if slide.current.text.isEmpty {
            print("No spoken context · manual only")
        }
        try await send(slide, on: socket)
    }
    func visibleIndex(_ position: Position) throws -> Int {
        guard position.id == deck.id, position.playing,
            let i = session.slides.firstIndex(where: { $0.number == position.current })
        else {
            throw Failure("Keynote playback stopped or the active deck changed. Start the show and reconnect.")
        }
        return i
    }
    let start = options.keynote ? try visibleIndex(Keynote.read(Position.self)) : session.index
    try await enter(start)
    let focusTarget = options.allowTerminal ? "Keynote or Terminal" : "Keynote"
    if options.auto && !reconnect {
        control.arm(now: ProcessInfo.processInfo.systemUptime)
        print("AUTO · Keep \(focusTarget) in front · Control-Option-P pauses · /arm after a manual override")
    } else if !options.auto && options.keynote {
        print("REHEARSAL · suggestions only · advance slides manually")
    }
    if reconnect {
        print("Fresh session · audio paused · /resume for suggestions or /arm for automatic playback")
    } else if audio != nil {
        print("Replaying PCM sample · microphone off")
    } else {
        print(
            options.mic
                ? "AWS microphone mode · /quit to stop"
                : "Text rehearsal · type a spoken line and press Return · /quit to stop")
    }
    if audio == nil {
        console.attach { line in queue.yield(line == "/quit" ? .stop : .line(line)) }
    }
    let renewal = Task {
        guard options.remote && options.keynote && audio == nil else { return }
        try await Task.sleep(for: .seconds(55 * 60))
        print("AgentCore session nearing expiry · reconnecting in two minutes")
        try await Task.sleep(for: .seconds(120))
        queue.finish(throwing: URLError(.networkConnectionLost))
    }
    defer { renewal.cancel() }
    for try await event in events {
        switch event {
        case .stop: return
        case .position(let position, let time):
            if time < lastRead { continue }
            if position.id == deck.id && !position.playing { return }
            if paused { continue }
            let index = try visibleIndex(position)
            if index != session.index { try await enter(index) }
        case .audio(let data, let source):
            guard !paused && hotkey?.isBlocked != true && generation == source else { continue }
            try await socket.send(.data(data))
            samples += data.count / 2
        case .line(let text):
            writeLive(live.endLine())
            if text == "/pause" && !paused {
                control.disarm()
                paused = true
                generation += 1
                playback?.cancel()
                if recording && audio == nil { microphone.stop() }
                recording = false
                try await send(Pause(connection: session.connection, visit: session.visit), on: socket)
                print("Paused · /resume to start a fresh visit")
                continue
            }
            if (text == "/resume" && paused) || (text == "/arm" && options.auto) {
                hotkey?.reset()
                if options.auto && text == "/arm" { control.arm(now: ProcessInfo.processInfo.systemUptime) }
                let i = options.keynote ? try visibleIndex(Keynote.read(Position.self)) : session.index
                lastRead = ProcessInfo.processInfo.systemUptime
                paused = false
                try await enter(i, reset: true)
                continue
            }
            if paused { continue }
            if !options.keynote && (text == "/next" || text == "/back") {
                let i = session.index + (text == "/next" ? 1 : -1)
                if session.slides.indices.contains(i) { try await enter(i) }
            } else if !options.mic && !text.isEmpty && !text.hasPrefix("/") {
                try await send(
                    Transcript(
                        connection: session.connection, visit: session.visit,
                        text: text), on: socket)
            }
        case .message(let response):
            if paused { continue }
            if response.type == "transcript" || response.type == "assessment" {
                writeLive(live.render(response, in: session))
            }
            if response.type == "transcript" { continue }
            if response.type == "assessment", response.connection == session.connection {
                timing.record(response, at: ProcessInfo.processInfo.systemUptime)
                continue
            }
            let wasReady = session.ready
            let cue = session.accept(response, samples: samples)
            if !cue && response.type == "decision" { timing.discard() }
            if session.ready && !wasReady {
                if options.mic && !recording {
                    let source = generation
                    if let audio {
                        playback = Task {
                            do {
                                try await play(audio) { queue.yield(.audio($0, source)) }
                                try await Task.sleep(for: .seconds(2))
                                queue.yield(.stop)
                            } catch is CancellationError {} catch { queue.finish(throwing: error) }
                        }
                    } else {
                        try await microphone.start { data in
                            guard let data else {
                                queue.finish(throwing: Failure("Audio conversion failed."))
                                return
                            }
                            if case .dropped = queue.yield(.audio(data, source)) {
                                queue.finish(throwing: Failure("Audio backlog. Restart rehearsal."))
                            }
                        }
                    }
                    recording = true
                }
                print(
                    recording
                        ? (audio == nil ? "Listening · AWS" : "Streaming sample · AWS")
                        : (options.remote ? "Connected · AgentCore text" : "Connected · local text"))
            }
            if cue {
                writeLive(live.endLine())
                if options.keynote {
                    let i = try visibleIndex(Keynote.read(Position.self))
                    lastRead = ProcessInfo.processInfo.systemUptime
                    if i != session.index {
                        try await enter(i)
                        continue
                    }
                }
                if options.auto && !paused && hotkey?.isBlocked == false
                    && control.request(
                        next: session.slides[session.index + 1].number,
                        audioLag: samples - (response.offset ?? 0),
                        now: ProcessInfo.processInfo.systemUptime)
                {
                    let expected = session.slides[session.index + 1].number
                    let result = try Keynote.advance(
                        document: deck.id, from: session.slides[session.index].number, next: expected,
                        allowTerminal: options.allowTerminal)
                    switch result {
                    case .unfocused:
                        control.cancelRequest()
                        print(
                            "Hold · Bring \(focusTarget) forward and repeat the ending. The old cue was discarded."
                        )
                        explainCue(response)
                        try await enter(session.index, reset: true)
                        continue
                    case .moved:
                        control.disarm()
                        let actual = try visibleIndex(Keynote.read(Position.self))
                        lastRead = ProcessInfo.processInfo.systemUptime
                        try await enter(actual)
                        continue
                    case .stopped:
                        print("Keynote playback stopped.")
                        return
                    case .changedDeck: throw Failure("Active Keynote deck changed. Automatic mode stopped.")
                    case .unexpectedNext:
                        throw Failure("The next visible slide changed. Check the deck before restarting.")
                    case .timedTransition:
                        throw Failure("Automatic or unknown slide transition. Use manual controls.")
                    case .sent: break
                    }
                    // Never retry. An ambiguous transition ends the session.
                    try await Task.sleep(for: .milliseconds(500))
                    let i = try visibleIndex(Keynote.read(Position.self))
                    lastRead = ProcessInfo.processInfo.systemUptime
                    guard session.slides[i].number == expected else {
                        throw Failure("Keynote did not confirm the expected slide. Automatic mode stopped.")
                    }
                    print("Automatic advance confirmed · slide \(expected)")
                    explainCue(response)
                    // End a single-cue fixture immediately after the verified readback.
                    if audio != nil && ProcessInfo.processInfo.environment["SLIDEPILOT_TEST_DOCUMENT"] == deck.id {
                        return
                    }
                    try await enter(i)
                    continue
                }
                timing.cue(at: ProcessInfo.processInfo.systemUptime)
                let next = session.slides[session.index + 1]
                print("→ Suggested · slide \(next.number) \(terminalText(next.title)) · advance manually")
                explainCue(response)
            }
        }
    }
}

@main struct App {
    static func main() {
        // Keep the main thread available for the global pause shortcut.
        Task.detached {
            await run()
            exit(0)
        }
        if CommandLine.arguments.dropFirst().first == "present" {
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApplication.shared.run()
        } else {
            dispatchMain()
        }
    }

    static func run() async {
        do {
            let options = try Options(Array(CommandLine.arguments.dropFirst()))
            let env = ProcessInfo.processInfo.environment
            switch options.command {
            case "help", "--help", "-h": print(help)
            case "doctor":
                print(
                    "Keynote · \(FileManager.default.fileExists(atPath: "/Applications/Keynote.app") ? "installed" : "not found in /Applications")"
                )
                print(
                    "Microphone · \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "authorized" : "not authorized yet or denied")"
                )
                print("AWS profile · \(env["AWS_PROFILE"] ?? "default") (credentials not checked)")
                if let arn = env["SLIDEPILOT_RUNTIME_ARN"] {
                    print("AgentCore · \(try Transport.region(arn)) (not contacted)")
                } else {
                    print("AgentCore · set SLIDEPILOT_RUNTIME_ARN to use --remote")
                }
                print("Open a deck and run slidepilot inspect to verify Automation access.")
            case "inspect":
                let deck = try options.deck()
                print("\(deck.visible.count) visible slides · \(deck.slides.count - deck.visible.count) skipped")
                for slide in deck.visible {
                    print("\(slide.number) · \(slide.title) · \(slide.context.text.count) context characters")
                }
            case "demo", "rehearse", "probe", "present":
                if options.remote && env["SLIDEPILOT_RUNTIME_ARN"] == nil {
                    throw Failure("Use scripts/remote.sh or set SLIDEPILOT_RUNTIME_ARN.")
                }
                let deck = ["rehearse", "present"].contains(options.command) ? try await prepare(options) : nil
                let console = Console()
                var retries = 0
                while true {
                    let request = try Transport.request(remote: options.remote)
                    let socket = URLSession.shared.webSocketTask(with: request)
                    socket.resume()
                    defer { socket.cancel(with: .normalClosure, reason: nil) }
                    do {
                        if options.command == "demo" {
                            try await demo(socket)
                        } else if options.command == "probe" {
                            try await probe(socket, pcm: options.pcm)
                        } else if let deck {
                            try await rehearse(
                                options, deck: deck, socket: socket, console: console, reconnect: retries > 0)
                        }
                        break
                    } catch {
                        if let failure = error as? URLError, options.remote, options.pcm == nil, options.keynote,
                            deck != nil, retries < 2,
                            [.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost]
                                .contains(failure.code)
                        {
                            retries += 1
                            print("Disconnected · manual control · reconnecting without queued audio")
                            socket.cancel(with: .goingAway, reason: nil)
                            try await Task.sleep(for: .seconds(retries))
                            continue
                        }
                        if let reason = socket.closeReason, !reason.isEmpty {
                            throw Failure(String(decoding: reason, as: UTF8.self))
                        }
                        if options.remote, let status = (socket.response as? HTTPURLResponse)?.statusCode,
                            status != 101
                        {
                            throw Failure(
                                "AgentCore handshake returned HTTP \(status). Check profile, ARN and runtime status."
                            )
                        }
                        if options.remote && error is URLError {
                            throw Failure("AgentCore socket unavailable (\((error as NSError).code)).")
                        }
                        if error is URLError {
                            throw Failure("Runtime unavailable. Check npm start in runtime/ and PORT.")
                        }
                        throw error
                    }
                }
            default: throw Failure(help)
            }
        } catch {
            FileHandle.standardError.write(Data("slidepilot: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
