import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var bed: BedController
    @AppStorage(BridgeClient.urlKey) private var savedURL = ""
    @AppStorage(BridgeClient.tokenKey) private var savedToken = ""

    @State private var url = ""
    @State private var token = ""
    @State private var checking = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://mac-mini.local:8080", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Clave", text: $token)
                    Button(checking ? "Probando..." : "Conectar") { Task { await connect() } }
                        .disabled(checking || url.isEmpty || token.isEmpty)
                    if bed.usesBridge {
                        Button("Dejar de usar la Mac mini", role: .destructive) { forget() }
                    }
                    if let result { Text(result).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Mac mini")
                } footer: {
                    Text("La dirección y la clave salen en la pantalla de la Mac mini cuando arranca el programa. Con la Mac mini conectada, ella le habla a la cama y el iPhone la suelta.")
                }

                if !bed.usesBridge {
                    Section("Bluetooth directo") {
                        StatusBanner()
                        Button("Desconectar", role: .destructive) { ble.disconnect() }
                        ForEach(ble.discoveredPeripherals, id: \.identifier) { p in
                            Button(p.name ?? p.identifier.uuidString) { ble.connect(p) }
                        }
                    }
                }

                Section("Acerca de") {
                    LabeledContent("Posición que informa la cama",
                                   value: bed.reported.map { "\($0.head) / \($0.feet)" } ?? "Ninguna todavía")
                    LabeledContent("Versión", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    Link("Protocolo Reverie (smartbed-mqtt)", destination: URL(string: "https://github.com/richardhopton/smartbed-mqtt")!)
                }
            }
            .navigationTitle("Ajustes")
            .onAppear { url = savedURL; token = savedToken }
        }
    }

    private func connect() async {
        guard let client = BridgeClient(urlString: url, token: token) else {
            result = "Esa dirección no es válida. Debe empezar con http://"
            return
        }
        checking = true
        defer { checking = false }
        do {
            try await client.check()
            savedURL = url
            savedToken = token
            bed.bridgeSettingsChanged()
            ScheduleRunner.shared.schedulesChanged()
            result = "Conectado con la Mac mini."
        } catch {
            result = error.localizedDescription
        }
    }

    private func forget() {
        let old = BridgeClient.saved
        savedURL = ""
        savedToken = ""
        url = ""
        token = ""
        bed.bridgeSettingsChanged()
        ScheduleRunner.shared.schedulesChanged()
        result = nil
        // Otherwise the Mac mini would keep running the old schedules and the night descent.
        guard let old else { return }
        Task {
            do {
                try await old.sync(schedules: [])
                try await old.stopNight()
                if var program = try await old.nightStatus().program {
                    program.enabled = false
                    try await old.saveNight(program)
                }
            } catch {
                result = "No pude avisarle a la Mac mini. Apaga el programa allá para que no siga moviendo la cama."
            }
        }
    }
}
