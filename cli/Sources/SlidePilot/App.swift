import AppKit
import Foundation

@main struct App {
    static func main() {
        // Keep the main thread available for the global pause shortcut.
        Task.detached {
            await run()
            exit(0)
        }
        if CommandLine.arguments.dropFirst().first == Command.present.rawValue {
            NSApplication.shared.setActivationPolicy(.accessory)
            NSApplication.shared.run()
        } else {
            dispatchMain()
        }
    }

    static func run() async {
        do {
            let options = try Options(Array(CommandLine.arguments.dropFirst()))
            try await execute(options)
        } catch {
            FileHandle.standardError.write(Data("slidepilot: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func execute(_ options: Options) async throws {
        switch options.command {
        case .help: print(help)
        case .doctor: try doctor()
        case .inspect: try inspect(options.source.load())
        case .demo: try await Connection(options: options).run { socket, _ in try await demo(socket) }
        case .probe:
            try await Connection(options: options).run { socket, _ in try await probe(socket, pcm: options.pcm) }
        case .rehearse, .present:
            let connection = try Connection(options: options)
            let show = try await Show(options: options)
            let console = Console()
            try await connection.run { socket, reconnect in
                let rehearsal = try Rehearsal(show: show, socket: socket, paused: reconnect)
                try await rehearsal.run(console: console)
            }
        }
    }
}
