import Foundation

actor ResetRadarClient {
    static let source = URL(string: "https://codex-reset.com/")!
    private let session = URLSession(configuration: .ephemeral)
    private var limitedUntil = Date.distantPast

    func fetch() async -> (Data?, Data?)? {
        while !Task.isCancelled, limitedUntil > Date() {
            try? await Task.sleep(for: .seconds(min(300, max(0, limitedUntil.timeIntervalSinceNow))))
        }
        guard !Task.isCancelled else { return nil }
        let timeline = await read("timeline")
        guard !Task.isCancelled, Date() >= limitedUntil else { return (timeline, nil) }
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
            let seconds = Int(retry).flatMap { $0 >= 0 ? Double($0) : nil }
            let deadline = format.date(from: retry) ?? Date().addingTimeInterval(seconds ?? 300)
            limitedUntil = max(Date().addingTimeInterval(60), deadline)
        }
        return http.statusCode == 200 ? data : nil
    }
}
