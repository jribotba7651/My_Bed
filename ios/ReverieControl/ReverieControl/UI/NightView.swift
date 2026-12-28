import SwiftUI

@MainActor
final class NightModel: ObservableObject {
    @Published var program = NightProgram()
    @Published private(set) var run: NightRun?
    @Published private(set) var error: String?
    @Published private(set) var loaded = false
    @Published private(set) var savedProgram: NightProgram?

    var hasChanges: Bool { loaded && program != savedProgram }

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(run?.isActive == true ? 10 : 30))
        }
    }

    func refresh() async {
        guard let bridge = BridgeClient.saved else { return }
        do {
            let status = try await bridge.nightStatus()
            run = status.run
            if !loaded, let p = status.program { program = p; savedProgram = p }
            loaded = true
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    func save() async {
        let p = program
        await perform { try await $0.saveNight(p) } onSuccess: { self.savedProgram = p }
    }

    func start() async {
        let p = program
        await perform { try await $0.startNight(p) }
    }

    func stop() async { await perform { try await $0.stopNight() } }

    private func perform(_ job: (BridgeClient) async throws -> Void, onSuccess: () -> Void = {}) async {
        guard let bridge = BridgeClient.saved else { return }
        do {
            try await job(bridge)
            onSuccess()
            await refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NightView: View {
    @EnvironmentObject var bed: BedController
    @StateObject private var model = NightModel()
    @State private var confirmingStart = false

    var body: some View {
        NavigationStack {
            Group {
                if bed.usesBridge { form } else { needsMac }
            }
            .navigationTitle("Noche")
        }
    }

    private var needsMac: some View {
        ContentUnavailableView(
            "Falta la Mac mini",
            systemImage: "macmini",
            description: Text("El iPhone se duerme de noche, así que la Mac mini es la que baja la cama. Conéctala en Ajustes.")
        )
    }

    private var form: some View {
        Form {
            if let run = model.run { runSection(run) }
            if let error = model.error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }

            Section {
                BedDialView(head: $model.program.head, feet: $model.program.feet)
                LabeledContent("Cabeza", value: "\(model.program.head)")
                LabeledContent("Pies", value: "\(model.program.feet)")
                Toggle("Ponerla en esta posición al empezar", isOn: $model.program.moveToStart)
            } header: {
                Text("Cómo empieza la noche")
            } footer: {
                if !model.program.moveToStart {
                    Text("Empieza desde donde esté. Solo funciona si tu cama informa su posición.")
                }
            }

            Section {
                DatePicker("Empieza a bajar", selection: time(\.startHour, \.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("Plana a las", selection: time(\.endHour, \.endMinute), displayedComponents: .hourAndMinute)
                DayPicker(mask: $model.program.daysOfWeekMask)
                Toggle("Hacerlo automáticamente", isOn: $model.program.enabled)
            } header: {
                Text("Horario")
            } footer: {
                Text(model.program.summary)
            }

            Section {
                Button(model.hasChanges ? "Guardar" : "Guardado") { Task { await model.save() } }
                    .disabled(!model.hasChanges)
                if model.run?.isActive != true {
                    Button("Empezar ahora") { confirmingStart = true }.disabled(!model.loaded)
                }
            }
        }
        .task { await model.poll() }
        .confirmationDialog("¿Empezar a bajar ahora?", isPresented: $confirmingStart, titleVisibility: .visible) {
            Button("Empezar") { Task { await model.start() } }
        } message: {
            Text(model.program.moveToStart
                 ? "La cama se va a mover a cabeza \(model.program.head) y pies \(model.program.feet), y de ahí baja poco a poco."
                 : "La cama baja poco a poco desde donde está.")
        }
    }

    @ViewBuilder
    private func runSection(_ run: NightRun) -> some View {
        Section("Esta noche") {
            if run.isActive {
                ProgressView(value: progress(run)) {
                    Text(run.status == .starting ? "Preparando la cama..." : "Bajando. Plana a las \(run.endDate.formatted(date: .omitted, time: .shortened))")
                } currentValueLabel: {
                    Text("Cabeza \(run.last.head), pies \(run.last.feet)")
                }
                if let error = run.lastError {
                    Label("\(error). Sigo intentando.", systemImage: "antenna.radiowaves.left.and.right.slash")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Button(role: .destructive) { Task { await model.stop() } } label: {
                    Label("Parar por esta noche", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                Label(finishedText(run), systemImage: run.status == .done ? "checkmark.circle" : "pause.circle")
                if let note = run.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private func progress(_ run: NightRun) -> Double {
        let total = Double(max(run.from.head, run.from.feet))
        guard total > 0 else { return 1 }
        return min(max(1 - Double(max(run.last.head, run.last.feet)) / total, 0), 1)
    }

    private func finishedText(_ run: NightRun) -> String {
        switch run.status {
        case .done: return "Terminó en cabeza \(run.last.head), pies \(run.last.feet)"
        case .stopped: return "La paraste en cabeza \(run.last.head), pies \(run.last.feet)"
        default: return "No se pudo completar"
        }
    }

    private func time(_ hour: WritableKeyPath<NightProgram, Int>, _ minute: WritableKeyPath<NightProgram, Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: model.program[keyPath: hour], minute: model.program[keyPath: minute],
                                  second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.program[keyPath: hour] = parts.hour ?? 0
            model.program[keyPath: minute] = parts.minute ?? 0
        }
    }
}

struct DayPicker: View {
    @Binding var mask: Int
    private let letters = ["D", "L", "M", "M", "J", "V", "S"]

    var body: some View {
        HStack {
            ForEach(1...7, id: \.self) { day in
                let bit = 1 << (day - 1)
                let on = mask & bit != 0
                Button { mask ^= bit } label: {
                    Text(letters[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                        .foregroundStyle(on ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(WeekdayMask.name(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
