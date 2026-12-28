import Foundation

/// Side view of the bed over a 180° dial. The head section lifts on the left, the feet on the right.
/// Angles are for drawing only: the bed works in 0-100 points and its real degrees are not known.
struct BedGeometry {
    enum Side { case head, feet }

    static let headMaxDegrees = 70.0
    static let feetMaxDegrees = 50.0

    let size: CGSize

    var seat: Double { size.width * 0.14 }
    var arm: Double { size.width * 0.34 }
    var baseline: Double { size.height - 44 }
    var dialRadius: Double { seat / 2 + arm + 14 }
    var dialCenter: CGPoint { CGPoint(x: size.width / 2, y: baseline) }

    static func maxDegrees(_ side: Side) -> Double { side == .head ? headMaxDegrees : feetMaxDegrees }

    func hinge(_ side: Side) -> CGPoint {
        CGPoint(x: size.width / 2 + (side == .head ? -seat : seat) / 2, y: baseline)
    }

    func radians(_ side: Side, value: Double) -> Double {
        value / 100 * Self.maxDegrees(side) * .pi / 180
    }

    func tip(_ side: Side, value: Double) -> CGPoint {
        let a = radians(side, value: value)
        let h = hinge(side)
        return CGPoint(x: h.x + (side == .head ? -1 : 1) * arm * cos(a), y: h.y - arm * sin(a))
    }

    /// 0-100 value for a finger at `point`.
    func value(_ side: Side, at point: CGPoint) -> Int {
        let h = hinge(side)
        let outward = side == .head ? h.x - point.x : point.x - h.x
        let up = h.y - point.y
        guard up > 0 else { return 0 }
        let degrees = atan2(up, outward) * 180 / .pi
        return Int((min(max(degrees / Self.maxDegrees(side), 0), 1) * 100).rounded())
    }
}
