import Foundation

struct Timing {
    private var suggested: Double?
    private var previousMiss: (visit: Int, at: Double)?
    private var inputTokens = 0, outputTokens = 0
    private var totalLatency = 0
    private var modelChecks = 0
    private let window = 1.5
    var late: Int { offsets.filter { $0 > window }.count }
    private(set) var offsets = [Double]()
    private(set) var missed = 0
    private(set) var excluded = 0
    private(set) var ignored = 0

    mutating func cue(at time: Double) {
        if suggested == nil { suggested = time }
    }

    mutating func change(at time: Double, eligible: Bool, visit: Int = 0) {
        defer { suggested = nil }
        previousMiss = nil
        guard eligible else {
            excluded += 1
            return
        }
        guard let suggested else {
            missed += 1
            previousMiss = (visit, time)
            return
        }
        offsets.append(suggested - time)
    }

    mutating func discard() { ignored += 1 }

    mutating func record(_ assessment: Response, at time: Double) {
        inputTokens += assessment.inputTokens ?? 0
        outputTokens += assessment.outputTokens ?? 0
        if let ms = assessment.latencyMs {
            totalLatency += ms
            modelChecks += 1
        }
        guard let old = previousMiss, assessment.visit == old.visit, assessment.approved == true,
            time >= old.at && time - old.at <= 4
        else { return }
        previousMiss = nil
        missed -= 1
        offsets.append(time - old.at)
    }

    var summary: String {
        let eligible = missed + offsets.count
        let onTime = offsets.filter { abs($0) <= window }.count
        let early = offsets.filter { $0 < -window }.count
        var result =
            "Rehearsal · \(onTime)/\(eligible) within \(window) s of observed next · \(early) early · \(late) late · \(missed) missed"
        result += "\n\(excluded) excluded changes · \(ignored) discarded decisions"
        if let distribution { result += "\n" + distribution }
        if modelChecks > 0 {
            let mean = totalLatency / modelChecks
            result +=
                "\nModel checks · \(modelChecks) · mean \(mean) ms · \(inputTokens) input / \(outputTokens) output tokens"
        }
        return result
    }

    private var distribution: String? {
        guard !offsets.isEmpty else { return nil }
        let sorted = offsets.map { abs($0) }.sorted()
        let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        return String(format: "Absolute cue offset · median %.2f s · p95 %.2f s", median, p95)
    }
}
