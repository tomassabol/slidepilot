import Foundation

struct Output {
    let options: Options
    private var live = LiveTranscript()

    init(options: Options) {
        self.options = options
    }

    func start(paused: Bool, focusTarget: String) {
        if options.auto && !paused {
            print("AUTO · Keep \(focusTarget) in front · Control-Option-P pauses · /arm after a manual override")
        } else if !options.auto && options.keynote {
            print("REHEARSAL · suggestions only · advance slides manually")
        }
        if paused {
            print("Fresh session · audio paused · /resume for suggestions or /arm for automatic playback")
        } else if options.pcm != nil {
            print("Replaying PCM sample · microphone off")
        } else if options.mic {
            print("AWS microphone mode · /quit to stop")
        } else {
            print("Text rehearsal · type a spoken line and press Return · /quit to stop")
        }
    }

    func ready() {
        if options.mic {
            print(options.pcm == nil ? "Listening · AWS" : "Streaming sample · AWS")
        } else {
            print(options.remote ? "Connected · AgentCore text" : "Connected · local text")
        }
    }

    func slide(_ visit: Visit) {
        let title = visit.current.title
        print("Slide \(visit.current.number) · \(title.isEmpty ? "Untitled" : title)")
        if visit.next == nil {
            print("Final slide · hold")
        } else if visit.current.text.isEmpty {
            print("No spoken context · manual only")
        }
    }

    func explain(_ response: Response, in session: Session) {
        guard options.transcript, let evidence = response.evidence else { return }
        if let why = evidence.explanation(marked: session.current.context.marked) { print("  \(why)") }
        print(options.mic ? "  Bedrock confirmed the current thought was complete." : "  Local text match.")
    }

    mutating func render(_ response: Response, in session: Session) {
        write(live.render(response, in: session))
    }

    mutating func endLine() { write(live.endLine()) }

    private func write(_ text: String) {
        guard !text.isEmpty else { return }
        print(text, terminator: "")
        fflush(stdout)
    }

    mutating func finish(timing: Timing, samples: Int) {
        endLine()
        guard !options.auto else { return }
        print(timing.summary)
        if options.mic {
            print(String(format: "Audio sent · %.1f s", Double(samples) / Double(PCM.sampleRate)))
        }
    }
}
