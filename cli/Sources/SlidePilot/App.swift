import AVFoundation
import Foundation

private let help = """
SlidePilot · read-only rehearsal
  slidepilot doctor
  slidepilot inspect [--script FILE]
  slidepilot demo
  slidepilot rehearse [--script FILE | --sample] [--mic]

Default source is the front Keynote presentation. Enter spoken lines in text mode.
--mic sends audio and slide context to AWS through a local runtime started with --aws.
Commands: /next and /back for scripts, /quit to stop. Keynote follows manual clicks.
"""

private struct Options {
    let command: String
    var script: String?
    var mic = false
    var sample = false
    var keynote: Bool { !sample && script == nil }

    init(_ args: [String]) throws {
        command = args.first ?? "help"
        var rest = args.dropFirst()
        while let arg = rest.popFirst() {
            switch arg {
            case "--script" where command == "inspect" || command == "rehearse":
                guard let path = rest.popFirst(), script == nil else { throw Failure(help) }
                script = path
            case "--sample" where command == "rehearse": sample = true
            case "--mic" where command == "rehearse": mic = true
            default: throw Failure(help)
            }
        }
        if sample && script != nil { throw Failure(help) }
    }

    func deck() throws -> Deck {
        if let script { return try Deck.script(String(contentsOfFile: script, encoding: .utf8)) }
        if sample { return .demo }
        return try Keynote.read(Deck.self)
    }
}

private enum Event {
    case line(String), message(Response), position(Position), audio(Data), stop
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
        guard let next = slide.next else { print("Final slide · hold"); break }
        print("  Speech · \(slide.current.text)")
        try await send(Transcript(connection: session.connection, visit: session.visit,
                                  text: slide.current.text), on: socket)
        guard session.accept(try await receive(socket), samples: 0) else { throw Failure("Expected a cue.") }
        print("  → Suggested · \(next.title)  (simulated click)")
    }
}

private func rehearse(_ options: Options, socket: URLSessionWebSocketTask) async throws {
    let deck = try options.deck()
    var session = try Session(deck: deck, mode: options.mic ? "mic" : "text")
    let (events, queue) = AsyncThrowingStream<Event, Error>.makeStream(bufferingPolicy: .bufferingOldest(24))
    let microphone = Microphone()
    var recording = false
    var samples = 0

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
                queue.yield(.position(position))
                try await Task.sleep(for: .milliseconds(350))
            }
        } catch { queue.finish(throwing: error) }
    }
    defer {
        if recording { microphone.stop() }
        queue.finish()
        reader.cancel()
        watch.cancel()
    }
    func enter(_ i: Int) async throws {
        let slide = session.enter(i)
        print("Slide \(slide.current.number) · \(slide.current.title)")
        if slide.next == nil { print("Final slide · hold") }
        else if slide.current.text.isEmpty { print("No spoken context · manual only") }
        try await send(slide, on: socket)
    }
    func visibleIndex(_ position: Position) throws -> Int {
        guard position.id == deck.id, position.playing,
              let i = session.slides.firstIndex(where: { $0.number == position.current })
        else { throw Failure("Keynote playback stopped or the active deck changed. Start the show and reconnect.") }
        return i
    }
    let start = options.keynote ? try visibleIndex(Keynote.read(Position.self)) : session.index
    try await enter(start)
    print(options.mic ? "AWS microphone mode · /quit to stop" : "Text rehearsal · type a spoken line and press Return · /quit to stop")
    DispatchQueue.global().async {
        while let line = readLine() {
            if line == "/quit" { break }
            queue.yield(.line(line))
        }
        queue.yield(.stop)
    }
    for try await event in events {
        switch event {
        case .stop: return
        case .position(let position):
            let index = try visibleIndex(position)
            if index != session.index { try await enter(index) }
        case .audio(let data):
            try await socket.send(.data(data))
            samples += data.count / 2
        case .line(let text):
            if !options.keynote && (text == "/next" || text == "/back") {
                let i = session.index + (text == "/next" ? 1 : -1)
                if session.slides.indices.contains(i) { try await enter(i) }
            } else if !options.mic && !text.isEmpty && !text.hasPrefix("/") {
                try await send(Transcript(connection: session.connection, visit: session.visit,
                                          text: text), on: socket)
            }
        case .message(let response):
            let wasReady = session.ready
            let cue = session.accept(response, samples: samples)
            if session.ready && !wasReady {
                if options.mic && !recording {
                    try await microphone.start { data in
                        guard let data else { queue.finish(throwing: Failure("Audio conversion failed.")); return }
                        if case .dropped = queue.yield(.audio(data)) {
                            queue.finish(throwing: Failure("Audio backlog. Restart rehearsal."))
                        }
                    }
                    recording = true
                }
                print(recording ? "Listening · AWS" : "Connected · local text")
            }
            if cue {
                if options.keynote {
                    let i = try visibleIndex(Keynote.read(Position.self))
                    if i != session.index { try await enter(i); continue }
                }
                print("→ Suggested · \(session.slides[session.index+1].title) · advance manually")
            }
        }
    }
}

@main struct App {
    static func main() async {
        do {
            let options = try Options(Array(CommandLine.arguments.dropFirst()))
            let env = ProcessInfo.processInfo.environment
            switch options.command {
            case "help", "--help", "-h": print(help)
            case "doctor":
                print("Keynote · \(FileManager.default.fileExists(atPath: "/Applications/Keynote.app") ? "installed" : "not found in /Applications")")
                print("Microphone · \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "authorized" : "not authorized yet or denied")")
                print("AWS profile · \(env["AWS_PROFILE"] ?? "default") (credentials not checked)")
                print("Open a deck and run slidepilot inspect to verify Automation access.")
            case "inspect":
                let deck = try options.deck()
                print("\(deck.visible.count) visible slides · \(deck.slides.count - deck.visible.count) skipped")
                for slide in deck.visible {
                    print("\(slide.number) · \(slide.title) · \(slide.context.text.count) context characters")
                }
            case "demo", "rehearse":
                guard let port = UInt16(env["PORT"] ?? "8080"), port != 0,
                      let url = URL(string: "ws://127.0.0.1:\(port)/ws") else { throw Failure("Invalid PORT.") }
                let socket = URLSession.shared.webSocketTask(with: url)
                socket.resume()
                defer { socket.cancel(with: .normalClosure, reason: nil) }
                do {
                    if options.command == "demo" { try await demo(socket) }
                    else { try await rehearse(options, socket: socket) }
                } catch {
                    if let reason = socket.closeReason { throw Failure(String(decoding: reason, as: UTF8.self)) }
                    if error is URLError { throw Failure("Runtime unavailable. Check npm start in runtime/ and PORT.") }
                    throw error
                }
            default: throw Failure(help)
            }
        } catch {
            FileHandle.standardError.write(Data("slidepilot: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
