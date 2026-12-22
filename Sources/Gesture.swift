// Turns raw finger positions into actions. No system calls, so it is easy to test.
// Coordinates are 0...1 with the origin at the bottom-left of the trackpad.

enum Edge: CaseIterable { case left, right, top, bottom }

enum Action: Equatable {
    case slide(Edge, Double)   // continuous change, -1...1
    case skip(Int)             // +1 forward, -1 back
    case mute
}

struct Finger { let id: Int; let x: Double; let y: Double }

struct Gesture {
    var edgeWidth = 0.12
    var sensitivity = 1.5
    var enabled = Set(Edge.allCases)

    private(set) var active: Edge?
    private var start: Finger?
    private var last: Finger?
    private var startTime = 0.0
    private var lastTap = -10.0
    private var travel = 0.0
    private var skipBuffer = 0.0
    private var blocked = false    // a second finger touched: ignore until all lift

    /// The finger is resting in the middle of the bottom edge (where a press means play/pause).
    var overPlayZone: Bool {
        guard !blocked, active == nil, enabled.contains(.bottom), let f = last else { return false }
        return f.y < edgeWidth + 0.03 && f.x > 0.3 && f.x < 0.7
    }

    mutating func update(_ fingers: [Finger], time: Double) -> [Action] {
        if fingers.isEmpty { return lift(time) }
        if fingers.count > 1 || blocked || (start != nil && start!.id != fingers[0].id) {
            blocked = true
            active = nil
            return []
        }
        let f = fingers[0]
        guard let s = start, let p = last else {
            start = f; last = f; startTime = time; travel = 0; skipBuffer = 0
            return []
        }
        last = f
        travel = max(travel, abs(f.x - s.x), abs(f.y - s.y))

        if let edge = active {
            let d = (edge == .left || edge == .right) ? f.y - p.y : f.x - p.x
            return emit(edge, d)
        }
        // Not active yet: the finger must start on an edge and move along it.
        for edge in Edge.allCases where enabled.contains(edge) && inZone(s, edge, edgeWidth) && inZone(f, edge, edgeWidth + 0.03) {
            let vertical = edge == .left || edge == .right
            let along = vertical ? f.y - s.y : f.x - s.x
            let across = vertical ? f.x - s.x : f.y - s.y
            if abs(along) > 0.03 && abs(along) > 1.5 * abs(across) {
                active = edge
                return emit(edge, along)
            }
        }
        return []
    }

    private mutating func emit(_ edge: Edge, _ delta: Double) -> [Action] {
        if edge != .bottom { return delta == 0 ? [] : [.slide(edge, delta * sensitivity)] }
        skipBuffer += delta * sensitivity
        var out: [Action] = []
        while abs(skipBuffer) >= 0.08 {
            let dir = skipBuffer > 0 ? 1 : -1
            out.append(.skip(dir))
            skipBuffer -= 0.08 * Double(dir)
        }
        return out
    }

    private mutating func lift(_ time: Double) -> [Action] {
        defer { start = nil; last = nil; active = nil; blocked = false }
        guard let s = start, !blocked, active == nil else { return [] }
        let corner = max(edgeWidth, 0.15)
        guard s.x > 1 - corner, s.y > 1 - corner, travel < 0.03, time - startTime < 0.25 else { return [] }
        if time - lastTap < 0.45 { lastTap = -10; return [.mute] }
        lastTap = time
        return []
    }

    private func inZone(_ f: Finger, _ edge: Edge, _ width: Double) -> Bool {
        switch edge {
        case .left: return f.x < width
        case .right: return f.x > 1 - width
        case .top: return f.y > 1 - width
        case .bottom: return f.y < width
        }
    }
}
