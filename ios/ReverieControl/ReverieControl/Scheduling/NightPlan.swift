import Foundation

/// What the Mac mini needs to lower the bed during the night. Mirrors RampProgram in bridge/src/ramp.ts.
struct NightProgram: Codable, Equatable {
    var enabled = false
    var startHour = 22
    var startMinute = 30
    var endHour = 6
    var endMinute = 30
    var daysOfWeekMask = 0b1111111
    var head = 40
    var feet = 20
    var moveToStart = true

    var durationMinutes: Int {
        let minutes = (endHour * 60 + endMinute) - (startHour * 60 + startMinute)
        return minutes > 0 ? minutes : minutes + 24 * 60
    }

    /// Same rule as gapMinutes() in the bridge: 10 minutes between moves unless drops would get big.
    var gapMinutes: Int {
        let range = max(head, feet)
        guard range > 0 else { return 10 }
        return max(1, min(10, durationMinutes * 4 / range))
    }

    var summary: String {
        let range = max(head, feet)
        guard range > 0 else { return "La cama ya estaría plana." }
        let minutesPerPoint = Double(durationMinutes) / Double(range)
        if minutesPerPoint >= Double(gapMinutes) {
            return "Baja 1 punto cada \(Int(minutesPerPoint.rounded())) minutos."
        }
        let points = max(1, Int((Double(gapMinutes) / minutesPerPoint).rounded()))
        return "Baja unos \(points) \(points == 1 ? "punto" : "puntos") cada \(gapMinutes) minutos."
    }
}

struct NightRun: Codable, Equatable {
    struct Pair: Codable, Equatable {
        var head: Int
        var feet: Int
    }
    enum Status: String, Codable { case starting, running, done, stopped, failed }

    var startedAt: Double
    var endAt: Double
    var from: Pair
    var last: Pair
    var moves: Int
    var status: Status
    var note: String?
    var lastError: String?
    var positionReported: Bool

    var isActive: Bool { status == .starting || status == .running }
    var endDate: Date { Date(timeIntervalSince1970: endAt / 1000) }
}

struct NightStatus: Codable, Equatable {
    var program: NightProgram?
    var run: NightRun?
}
