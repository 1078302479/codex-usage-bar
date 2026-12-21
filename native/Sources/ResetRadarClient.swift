import Foundation

actor ResetRadarClient {
    static let source = URL(string: "https://codex-reset.com/")!
    private let session = URLSession(configuration: .ephemeral)
    private var next = Date.distantPast

    func fetch() async -> (Data?, Data?)? {
        guard Date() >= next else { return nil }
        next = Date().addingTimeInterval(60)
        let timeline = await read("timeline")
        guard !Task.isCancelled, next.timeIntervalSinceNow <= 60 else { return (timeline, nil) }
        return (timeline, await read("forecast"))
    }

    private func read(_ name: String) async -> Data? {
        var request = URLRequest(url: Self.source.appendingPathComponent("api/" + name), timeoutInterval: 15)
        request.setValue("CodexUsageBar/1.0 (+https://github.com/1078302479/codex-usage-bar)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 429 {
            let retry = http.value(forHTTPHeaderField: "Retry-After") ?? ""
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
            next = max(next, format.date(from: retry) ?? Date().addingTimeInterval(Double(retry) ?? 300))
        }
        return http.statusCode == 200 ? data : nil
    }
}
