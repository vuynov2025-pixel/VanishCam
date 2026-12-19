// Time-based state machine, independent of AVFoundation and frame rate.
enum Effect: Int, CaseIterable, Identifiable {
    case vanish, substitution, particles, teleport, crows
    var id: Int { rawValue }
    var name: String { ["Растворение", "Подмена", "Частицы", "Телепорт", "Вороны"][rawValue] }
    var icon: String { ["circle.dotted", "cloud.fill", "sparkles", "bolt.fill", "bird.fill"][rawValue] }
    var hint: String {
        switch self {
        case .vanish, .particles: return "Покажите V двумя пальцами"
        case .substitution: return "Соедините ладони пальцами вверх"
        case .teleport: return "Два прямых пальца вместе у лба"
        case .crows: return "Соедините кисти перед грудью"
        }
    }
    var duration: Double { [3.6, 1.45, 2.1, 0.25, 5][rawValue] }
    var reversible: Bool { self == .teleport || self == .crows }
}

enum Phase { case live, calibrating, ready, leaving, gone, returning }
enum Event: Equatable { case capture, out, back }

struct Timeline {
    var mode: Effect = .crows
    var hold = 1.0
    private(set) var phase: Phase = .live
    private(set) var since = 0.0
    private var released: Double?
    private var began: Double?
    private var armed = true
    var busy: Bool { phase == .leaving || phase == .returning }
    var hasPlate: Bool { phase != .live && phase != .calibrating }

    mutating func clear() {
        phase = .live
        began = nil; released = nil; armed = true
    }
    mutating func calibrate(_ now: Double) {
        clear(); phase = .calibrating; since = now
    }
    mutating func select(_ effect: Effect) {
        if hasPlate { phase = .ready }
        mode = effect
        requireRelease()
    }
    mutating func requireRelease() {
        began = nil; released = nil; armed = false
    }
    mutating func advance(_ now: Double) -> Event? {
        let age = now - since
        if phase == .calibrating && age >= 4 {
            phase = .ready; armed = true
            return .capture
        }
        if phase == .leaving && age >= mode.duration { phase = .gone }
        if phase == .returning && age >= returnTime { phase = .ready }
        return nil
    }
    var returnTime: Double { mode == .crows ? 4 : (mode == .teleport ? mode.duration : 0.32) }
    func progress(_ now: Double) -> Double {
        switch phase {
        case .gone: return 1
        case .leaving: return min(1, max(0, (now - since) / mode.duration))
        case .returning: return max(0, min(1, 1 - (now - since) / returnTime))
        default: return 0
        }
    }
    func held(_ now: Double) -> Double {
        guard mode == .teleport, let began else { return 0 }
        return min(1, max(0, (now - began) / hold))
    }
    mutating func trigger(_ now: Double, manual: Bool) -> Event? {
        guard phase == .ready || phase == .gone else { return nil }
        if manual && mode == .teleport { return nil }
        if !manual && phase == .gone && !mode.reversible { return nil }
        armed = false; released = nil; began = nil; since = now
        phase = phase == .gone ? .returning : .leaving
        return phase == .leaving ? .out : .back
    }
    mutating func gesture(_ matches: Bool, _ now: Double) -> Event? {
        guard phase == .ready || phase == .gone else { return nil }
        if !matches {
            began = nil
            if released == nil { released = now }
            if now - (released ?? now) >= 0.3 { armed = true }
            return nil
        }
        released = nil
        guard armed else { return nil }
        if began == nil { began = now }
        if mode == .teleport && held(now) < 1 { return nil }
        return trigger(now, manual: false)
    }
}
