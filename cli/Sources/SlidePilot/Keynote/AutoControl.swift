struct AutoControl {
    private(set) var armed = false
    private(set) var pending: Int?
    private var entered = 0.0

    mutating func arm(now: Double) {
        guard pending == nil else { return }
        armed = true
        entered = now
    }

    mutating func disarm() {
        armed = false
        pending = nil
    }

    // Keynote rejected the cue before any write. Never replay it.
    mutating func cancelRequest() {
        pending = nil
    }

    mutating func request(next: Int?, audioLag: Int, now: Double) -> Bool {
        guard armed, pending == nil, let next, now - entered >= 2,
            (0...PCM.sampleRate * 2).contains(audioLag)
        else { return false }
        pending = next
        return true
    }

    mutating func observe(_ number: Int, now: Double) {
        if pending != number {
            disarm()
            return
        }
        pending = nil
        entered = now
    }
}
