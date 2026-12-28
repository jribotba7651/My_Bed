import Foundation
import Combine

/// Single entry point for moving the bed. Goes through the Mac mini when one is configured,
/// otherwise straight over Bluetooth.
@MainActor
final class BedController: ObservableObject {
    static let shared = BedController()

    private let ble: BLEManager
    private var cancellables: Set<AnyCancellable> = []

    /// Where the person wants head and feet, 0 (flat) to 100.
    @Published var head = 0
    @Published var feet = 0
    /// Last position the bed itself reported. Stays nil if this bed does not report one.
    @Published private(set) var reported: ReverieStatus?
    @Published private(set) var lastError: String?
    @Published private(set) var usesBridge = BridgeClient.saved != nil

    @Published var headMassageLevel: UInt8 = 0
    @Published var feetMassageLevel: UInt8 = 0
    @Published var waveLevel: UInt8 = 1

    private init() {
        ble = BLEManager.shared
        ble.$status
            .compactMap { $0 }
            .sink { [weak self] in self?.accept($0) }
            .store(in: &cancellables)
    }

    func bridgeSettingsChanged() {
        usesBridge = BridgeClient.saved != nil
        lastError = nil
        // The bed is assumed to take one connection at a time: leave it to the Mac mini.
        if usesBridge { ble.disconnect() } else { ble.reconnectSavedIfNeeded() }
    }

    func send(_ command: ReverieCommand) {
        guard let bridge = BridgeClient.saved else { ble.send(command); return }
        Task {
            do {
                try await bridge.send(command)
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func refreshPosition() async {
        guard let bridge = BridgeClient.saved else { return }
        do {
            if let p = try await bridge.position() { accept(ReverieStatus(head: p.head, feet: p.feet)) }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func accept(_ status: ReverieStatus) {
        if reported == nil { head = status.head; feet = status.feet }
        reported = status
    }

    // MARK: Position

    func moveHead(to value: Int) {
        head = min(max(value, 0), 100)
        send(.headMove(position: UInt8(head)))
    }

    func moveFeet(to value: Int) {
        feet = min(max(value, 0), 100)
        send(.feetMove(position: UInt8(feet)))
    }

    func stop() { send(.motorStop) }

    func flat() { head = 0; feet = 0; send(.flat) }
    func zeroG() { send(.zeroG) }
    func antiSnore() { send(.antiSnore) }
    func recall(_ n: Int) { send(.recallMemory(n)) }
    func program(_ n: Int) { send(.programMemory(n)) }
    func toggleLight() { send(.underBedLightToggle) }

    // MARK: Massage

    func setHeadMassage(_ level: UInt8) {
        headMassageLevel = min(level, 10)
        send(.massageHead(level: headMassageLevel))
    }

    func setFeetMassage(_ level: UInt8) {
        feetMassageLevel = min(level, 10)
        send(.massageFoot(level: feetMassageLevel))
    }

    func setWave(_ level: UInt8) {
        waveLevel = max(1, min(level, 4))
        send(.massageWave(level: waveLevel))
    }
}
