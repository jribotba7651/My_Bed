import SwiftUI

struct ControlView: View {
    @EnvironmentObject var bed: BedController

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    StatusBanner()

                    BedDialView(head: $bed.head, feet: $bed.feet, reported: bed.reported) { side, value in
                        side == .head ? bed.moveHead(to: value) : bed.moveFeet(to: value)
                    }
                    .padding(.horizontal, 4)

                    HStack(spacing: 12) {
                        FineControl(title: "Cabeza", tint: .indigo, value: bed.head) { bed.moveHead(to: $0) }
                        FineControl(title: "Pies", tint: .teal, value: bed.feet) { bed.moveFeet(to: $0) }
                    }

                    Button(role: .destructive) { bed.stop() } label: {
                        Label("Parar", systemImage: "stop.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)

                    HStack(spacing: 12) {
                        preset("Flat", "bed.double") { bed.flat() }
                        preset("Zero-G", "moon.stars") { bed.zeroG() }
                        preset("Anti-Snore", "wind") { bed.antiSnore() }
                    }
                    memories
                    Button { bed.toggleLight() } label: {
                        Label("Luz debajo de la cama", systemImage: "lightbulb")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Mi cama")
        }
    }

    private var memories: some View {
        VStack(alignment: .leading) {
            Text("Memorias").font(.headline)
            HStack {
                ForEach(1...4, id: \.self) { n in
                    Button { bed.recall(n) } label: { Text("M\(n)").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .contextMenu {
                            Button("Guardar la posición actual en M\(n)") { bed.program(n) }
                        }
                }
            }
        }
    }

    private func preset(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
    }
}

struct StatusBanner: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var bed: BedController

    var body: some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(text).font(.subheadline)
            Spacer()
            if bed.usesBridge {
                Button("Probar") { Task { await bed.refreshPosition() } }
            } else if !isConnected {
                Button("Buscar") { ble.startScan() }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var isConnected: Bool {
        if case .connected = ble.state { return true }
        return false
    }

    private var color: Color {
        if bed.usesBridge { return bed.lastError == nil ? .green : .red }
        switch ble.state {
        case .connected: return .green
        case .scanning, .connecting: return .orange
        default: return .red
        }
    }

    private var text: String {
        if bed.usesBridge { return bed.lastError ?? "Por la Mac mini" }
        switch ble.state {
        case .poweredOff: return "Bluetooth apagado"
        case .unauthorized: return "Bluetooth no autorizado"
        case .unsupported: return "Bluetooth no soportado"
        case .ready: return "Sin conectar"
        case .scanning: return "Buscando cama..."
        case .connecting(let n): return "Conectando a \(n)..."
        case .connected(let n): return "Conectado: \(n)"
        case .disconnected: return "Desconectado"
        }
    }
}
