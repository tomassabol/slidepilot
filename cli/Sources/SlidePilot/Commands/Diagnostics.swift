import AVFoundation
import Foundation

func doctor() throws {
    let env = ProcessInfo.processInfo.environment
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
}

func inspect(_ deck: Deck) {
    print("\(deck.visible.count) visible slides · \(deck.slides.count - deck.visible.count) skipped")
    for slide in deck.visible {
        print("\(slide.number) · \(slide.title) · \(slide.context.text.count) context characters")
    }
}
