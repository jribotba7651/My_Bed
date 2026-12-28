import SwiftUI

/// The bed seen from the side. Drag either end to set its position.
struct BedDialView: View {
    @Binding var head: Int
    @Binding var feet: Int
    /// Where the bed says it is, drawn as a faint outline.
    var reported: ReverieStatus?
    var onCommit: (BedGeometry.Side, Int) -> Void = { _, _ in }

    @State private var dragging: BedGeometry.Side?

    var body: some View {
        GeometryReader { proxy in
            let g = BedGeometry(size: proxy.size)
            ZStack {
                DialTicks(geometry: g)
                if let reported {
                    mattress(g, head: Double(reported.head), feet: Double(reported.feet))
                        .stroke(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round))
                }
                frame(g)
                mattress(g, head: Double(head), feet: Double(feet))
                    .stroke(LinearGradient(colors: [.indigo, .teal], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round))
                pillow(g)
                handle(g, .head, value: $head)
                handle(g, .feet, value: $feet)
            }
            .coordinateSpace(name: "bed")
        }
        .aspectRatio(1.65, contentMode: .fit)
        .sensoryFeedback(.selection, trigger: head)
        .sensoryFeedback(.selection, trigger: feet)
    }

    private func mattress(_ g: BedGeometry, head: Double, feet: Double) -> Path {
        Path { p in
            p.move(to: g.tip(.head, value: head))
            p.addLine(to: g.hinge(.head))
            p.addLine(to: g.hinge(.feet))
            p.addLine(to: g.tip(.feet, value: feet))
        }
    }

    private func frame(_ g: BedGeometry) -> some View {
        Path { p in
            let y = g.baseline + 22
            let left = g.dialCenter.x - g.dialRadius + 14
            let right = g.dialCenter.x + g.dialRadius - 14
            p.move(to: CGPoint(x: left, y: y)); p.addLine(to: CGPoint(x: right, y: y))
            for x in [left + 14, right - 14] {
                p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + 14))
            }
        }
        .stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 5, lineCap: .round))
    }

    private func pillow(_ g: BedGeometry) -> some View {
        let a = g.radians(.head, value: Double(head))
        let tip = g.tip(.head, value: Double(head))
        // Back along the arm from the tip, then out from the mattress surface.
        let x = tip.x + 40 * cos(a) + 17 * sin(a)
        let y = tip.y + 40 * sin(a) - 17 * cos(a)
        return Capsule()
            .fill(.background)
            .overlay(Capsule().stroke(Color.indigo.opacity(0.5), lineWidth: 2))
            .frame(width: 46, height: 16)
            .rotationEffect(.radians(a))
            .position(x: x, y: y)
    }

    private func handle(_ g: BedGeometry, _ side: BedGeometry.Side, value: Binding<Int>) -> some View {
        let active = dragging == side
        return Circle()
            .fill(.background)
            .overlay(Circle().stroke(side == .head ? Color.indigo : Color.teal, lineWidth: 4))
            .frame(width: active ? 38 : 30, height: active ? 38 : 30)
            .shadow(radius: active ? 6 : 2)
            .frame(width: 60, height: 60)
            .contentShape(Circle())
            .position(g.tip(side, value: Double(value.wrappedValue)))
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("bed"))
                    .onChanged { drag in
                        dragging = side
                        value.wrappedValue = g.value(side, at: drag.location)
                    }
                    .onEnded { _ in
                        dragging = nil
                        onCommit(side, value.wrappedValue)
                    }
            )
            .animation(.snappy, value: active)
            .accessibilityElement()
            .accessibilityLabel(side == .head ? "Cabeza" : "Pies")
            .accessibilityValue("\(value.wrappedValue) de 100")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : -1
                value.wrappedValue = min(max(value.wrappedValue + step, 0), 100)
                onCommit(side, value.wrappedValue)
            }
    }
}

private struct DialTicks: View {
    let geometry: BedGeometry

    var body: some View {
        Canvas { context, _ in
            let c = geometry.dialCenter
            let r = geometry.dialRadius
            var arc = Path()
            arc.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            context.stroke(arc, with: .color(.secondary.opacity(0.25)), lineWidth: 1.5)

            for degree in stride(from: 0, through: 180, by: 10) {
                let a = Double(degree) * .pi / 180
                let major = degree % 30 == 0
                let inner = r - (major ? 12 : 6)
                var tick = Path()
                tick.move(to: CGPoint(x: c.x - r * cos(a), y: c.y - r * sin(a)))
                tick.addLine(to: CGPoint(x: c.x - inner * cos(a), y: c.y - inner * sin(a)))
                context.stroke(tick, with: .color(.secondary.opacity(major ? 0.5 : 0.25)), lineWidth: major ? 2 : 1)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Number with one-point buttons, for fine adjustments.
struct FineControl: View {
    let title: String
    let tint: Color
    let value: Int
    let onChange: (Int) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            HStack(spacing: 10) {
                button("minus", "Bajar un punto") { onChange(value - 1) }.disabled(value <= 0)
                button("plus", "Subir un punto") { onChange(value + 1) }.disabled(value >= 100)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline).frame(width: 44, height: 32)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .accessibilityLabel("\(label), \(title)")
    }
}
