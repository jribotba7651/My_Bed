import Foundation

/// Talks to the service running on the Mac mini.
struct BridgeClient {
    struct RemoteSchedule: Codable {
        let id: String
        let name: String
        let hour: Int
        let minute: Int
        let daysOfWeekMask: Int
        let command: ReverieCommand
        let enabled: Bool
    }

    struct BridgeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct ErrorBody: Decodable { let error: String }
    private struct ScheduleBody: Encodable { let schedules: [RemoteSchedule] }
    private struct CommandBody: Encodable { let command: ReverieCommand }
    private struct PositionBody: Decodable {
        struct Position: Decodable { let head: Int; let feet: Int }
        let position: Position?
    }

    static let urlKey = "bridgeURL"
    static let tokenKey = "bridgeToken"

    let baseURL: URL
    let token: String

    init?(urlString: String, token: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "http" || url.scheme == "https", url.host != nil else {
            return nil
        }
        baseURL = url
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The saved Mac mini, or nil when the phone talks to the bed directly.
    static var saved: BridgeClient? {
        let defaults = UserDefaults.standard
        return BridgeClient(urlString: defaults.string(forKey: urlKey) ?? "",
                            token: defaults.string(forKey: tokenKey) ?? "")
    }

    func check() async throws { _ = try await request("GET", "health") }

    func send(_ command: ReverieCommand) async throws {
        _ = try await request("POST", "command", body: CommandBody(command: command))
    }

    func position() async throws -> (head: Int, feet: Int)? {
        let data = try await request("GET", "position")
        return try JSONDecoder().decode(PositionBody.self, from: data).position.map { ($0.head, $0.feet) }
    }

    func sync(schedules: [RemoteSchedule]) async throws {
        _ = try await request("PUT", "schedules", body: ScheduleBody(schedules: schedules))
    }

    func nightStatus() async throws -> NightStatus {
        try JSONDecoder().decode(NightStatus.self, from: try await request("GET", "ramp"))
    }

    func saveNight(_ program: NightProgram) async throws { _ = try await request("PUT", "ramp", body: program) }
    func startNight(_ program: NightProgram) async throws { _ = try await request("POST", "ramp/start", body: program) }
    func stopNight() async throws { _ = try await request("POST", "ramp/stop") }

    private func request(_ method: String, _ path: String) async throws -> Data {
        try await perform(method, path, body: nil)
    }

    private func request<Body: Encodable>(_ method: String, _ path: String, body: Body) async throws -> Data {
        try await perform(method, path, body: try JSONEncoder().encode(body))
    }

    private func perform(_ method: String, _ path: String, body: Data?) async throws -> Data {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 45 // finding the bed over Bluetooth can take a while
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw BridgeError(message: "No encuentro la Mac mini en la red")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 { throw BridgeError(message: "La clave de la Mac mini no es correcta") }
            let detail = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
            throw BridgeError(message: detail ?? "La Mac mini respondió con error \(code)")
        }
        return data
    }
}
