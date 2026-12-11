import Foundation

let help = """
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

enum Command: String {
    case help, doctor, inspect, demo, rehearse, present, probe
}

struct Options {
    let command: Command
    let source: DeckSource
    private(set) var pcm: String?
    private(set) var remote = false
    private(set) var transcript = false
    private(set) var allowTerminal = false
    private let microphone: Bool

    var auto: Bool { command == .present }
    var mic: Bool { microphone || auto || pcm != nil }
    var keynote: Bool {
        if case .keynote = source { return true }
        return false
    }
    var canReconnect: Bool {
        remote && keynote && pcm == nil && (command == .rehearse || auto)
    }

    init(_ args: [String]) throws {
        let name = args.first ?? "help"
        guard let command = Command(rawValue: ["--help", "-h"].contains(name) ? "help" : name) else {
            throw Failure(help)
        }
        self.command = command
        var rest = args.dropFirst()
        var notes: String?
        var script: String?
        var sample = false
        var microphone = false
        var automatic = false
        var noBuilds = false

        func path() throws -> String {
            guard let value = rest.popFirst() else { throw Failure(help) }
            return value
        }

        while let flag = rest.popFirst() {
            switch flag {
            case "--script" where [.inspect, .rehearse].contains(command) && script == nil: script = try path()
            case "--notes" where [.inspect, .present, .rehearse].contains(command): notes = try path()
            case "--pcm" where [.probe, .present, .rehearse].contains(command): pcm = try path()
            case "--auto" where command == .present: automatic = true
            case "--no-builds" where command == .present: noBuilds = true
            case "--allow-terminal" where command == .present: allowTerminal = true
            case "--remote" where command != .inspect && command != .help: remote = true
            case "--sample" where command == .rehearse: sample = true
            case "--transcript" where [.rehearse, .present].contains(command): transcript = true
            case "--mic" where command == .rehearse: microphone = true
            default: throw Failure(help)
            }
        }
        if command == .present && !(automatic && noBuilds) {
            throw Failure("Automatic playback requires --auto --no-builds on a deck without builds.")
        }
        self.microphone = microphone
        switch (sample, script, notes) {
        case (true, nil, nil): source = .sample
        case (false, let path?, nil): source = .script(path)
        case (false, nil, _): source = .keynote(notes: notes)
        default: throw Failure(help)
        }
    }
}
