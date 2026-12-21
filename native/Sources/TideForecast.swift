import Foundation

struct TideQuotaHistory {
    struct Sample: Codable, Equatable, Sendable {
        let date: Date
        let remaining: Double
    }

    struct Projection {
        enum PaceStatus: Equatable, Sendable {
            case safe
            case tight
            case willExhaust
        }

        static let tightRemainingThreshold: Double = 10

        let samples: [Sample]
        let reset: Date
        let exhaustion: Date?
        let remainingAtReset: Double

        var paceStatus: PaceStatus {
            if exhaustion != nil { return .willExhaust }
            return remainingAtReset < Self.tightRemainingThreshold ? .tight : .safe
        }
    }

    struct LongTermProjection: Equatable, Sendable {
        let reset: Date
        let exhaustion: Date?
        let remainingAtReset: Double
        let estimatedDaysRemaining: Double?
        let windowLabel: String
    }

    private struct Series: Codable {
        let reset: Date
        var samples: [Sample]

        mutating func prune(at date: Date, retention: TimeInterval) {
            samples.removeAll { date.timeIntervalSince($0.date) > retention }
            if samples.count > 1_200 { samples.removeFirst(samples.count - 1_200) }
        }
    }

    private struct StoredHistory: Codable {
        let scope: String
        let buckets: [String: Series]
        let secondaryBuckets: [String: Series]
        let persistedAt: Date
    }

    private static let primaryRetention: TimeInterval = 18_000
    private static let secondaryRetention: TimeInterval = 86_400

    private let defaults: UserDefaults?
    private let storageKey: String?
    private var scope: String?
    private var buckets: [String: Series] = [:]
    private var secondaryBuckets: [String: Series] = [:]
    private var lastPersistedAt: Date?
    private var persistedPrimaryRemaining: [String: Double] = [:]
    private var persistedSecondaryRemaining: [String: Double] = [:]

    init(defaults: UserDefaults? = nil, storageKey: String? = nil) {
        self.defaults = defaults
        self.storageKey = storageKey
        guard let storageKey, let data = defaults?.data(forKey: storageKey),
              let stored = try? JSONDecoder().decode(StoredHistory.self, from: data) else { return }

        let reference = max(Date(), stored.persistedAt)
        scope = stored.scope
        buckets = Self.pruned(stored.buckets, at: reference, retention: Self.primaryRetention)
        secondaryBuckets = Self.pruned(stored.secondaryBuckets, at: reference, retention: Self.secondaryRetention)
        lastPersistedAt = stored.persistedAt
        persistedPrimaryRemaining = stored.buckets.compactMapValues { $0.samples.last?.remaining }
        persistedSecondaryRemaining = stored.secondaryBuckets.compactMapValues { $0.samples.last?.remaining }
    }

    mutating func reset() {
        scope = nil
        buckets.removeAll()
        secondaryBuckets.removeAll()
        lastPersistedAt = nil
        persistedPrimaryRemaining.removeAll()
        persistedSecondaryRemaining.removeAll()
        if let storageKey { defaults?.removeObject(forKey: storageKey) }
    }

    mutating func record(_ snapshot: QuotaSnapshot) {
        let scopeChanged = scope != snapshot.accountScope
        if scopeChanged {
            reset()
            scope = snapshot.accountScope
        }
        guard let scope else { return }

        let date = snapshot.observedAt
        let primaryChanged = Self.record(snapshot.buckets, window: \.primary, at: date,
                                         retention: Self.primaryRetention, in: &buckets,
                                         persistedRemaining: persistedPrimaryRemaining)
        let secondaryChanged = Self.record(snapshot.buckets, window: \.secondary, at: date,
                                           retention: Self.secondaryRetention, in: &secondaryBuckets,
                                           persistedRemaining: persistedSecondaryRemaining)
        guard let defaults, let storageKey,
              scopeChanged || primaryChanged || secondaryChanged ||
              lastPersistedAt.map({ date.timeIntervalSince($0) >= 60 }) != false else { return }

        let stored = StoredHistory(scope: scope, buckets: buckets, secondaryBuckets: secondaryBuckets, persistedAt: date)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: storageKey)
        lastPersistedAt = date
        persistedPrimaryRemaining = buckets.compactMapValues { $0.samples.last?.remaining }
        persistedSecondaryRemaining = secondaryBuckets.compactMapValues { $0.samples.last?.remaining }
    }

    private static func pruned(_ seriesByID: [String: Series], at date: Date,
                               retention: TimeInterval) -> [String: Series] {
        seriesByID.compactMapValues { series in
            var series = series
            series.prune(at: max(date, series.samples.last?.date ?? date), retention: retention)
            return series.samples.isEmpty ? nil : series
        }
    }

    // Returns whether a reset or a material change calls for an immediate save.
    private static func record(_ observedBuckets: [QuotaBucket], window: KeyPath<QuotaBucket, QuotaWindow?>,
                               at date: Date, retention: TimeInterval, in seriesByID: inout [String: Series],
                               persistedRemaining: [String: Double]) -> Bool {
        let observedIDs = Set(observedBuckets.map(\.id))
        let previousCount = seriesByID.count
        seriesByID = seriesByID.filter { observedIDs.contains($0.key) }
        var changed = seriesByID.count != previousCount

        for bucket in observedBuckets {
            let previous = seriesByID[bucket.id]
            guard let window = bucket[keyPath: window], let reset = window.resetDate, date < reset,
                  let remaining = window.remaining else {
                if seriesByID.removeValue(forKey: bucket.id) != nil { changed = true }
                continue
            }
            if let latest = previous?.samples.last, date <= latest.date { continue }

            if previous?.reset != reset { changed = true }
            if let saved = persistedRemaining[bucket.id], abs(remaining - saved) >= 1 { changed = true }

            var series = previous.flatMap { $0.reset == reset ? $0 : nil } ?? Series(reset: reset, samples: [])
            // Replenishment breaks the consumption trend even when the reset timestamp stays the same.
            if let last = series.samples.last, remaining > last.remaining { series.samples.removeAll() }
            series.samples.append(Sample(date: date, remaining: remaining))
            series.prune(at: date, retention: retention)
            seriesByID[bucket.id] = series
        }
        return changed
    }

    func projection(bucket: QuotaBucket?, now: Date) -> Projection? {
        guard let bucket, let series = buckets[bucket.id], series.reset == bucket.primary?.resetDate,
              let last = series.samples.last,
              (0...QuotaPresentation.staleAfter).contains(now.timeIntervalSince(last.date)),
              now < series.reset else { return nil }
        let recent = series.samples.drop { last.date.timeIntervalSince($0.date) > 1800 }
        guard recent.count >= 3, let first = recent.first, last.date.timeIntervalSince(first.date) >= 300 else { return nil }
        let rate = Self.weightedRate(recent, decay: 600)
        let secondsToReset = series.reset.timeIntervalSince(last.date)
        let remainingAtReset = max(0, last.remaining - rate * secondsToReset)
        let exhaustion = Self.exhaustion(from: last, rate: rate, secondsToReset: secondsToReset)
        return Projection(samples: series.samples, reset: series.reset, exhaustion: exhaustion,
                          remainingAtReset: remainingAtReset)
    }

    func longTermProjection(bucket: QuotaBucket?, now: Date) -> LongTermProjection? {
        guard let bucket, let window = bucket.secondary, let series = secondaryBuckets[bucket.id],
              series.reset == window.resetDate, let last = series.samples.last,
              (0...QuotaPresentation.staleAfter).contains(now.timeIntervalSince(last.date)),
              now < series.reset else { return nil }
        let recent = series.samples.drop { now.timeIntervalSince($0.date) > Self.secondaryRetention }
        guard let first = recent.first, last.date.timeIntervalSince(first.date) >= 1_800 else { return nil }

        let rate = Self.weightedRate(recent, decay: 21_600)
        let secondsToReset = series.reset.timeIntervalSince(last.date)
        return LongTermProjection(
            reset: series.reset,
            exhaustion: Self.exhaustion(from: last, rate: rate, secondsToReset: secondsToReset),
            remainingAtReset: max(0, last.remaining - rate * secondsToReset),
            estimatedDaysRemaining: rate > 0 ? (last.remaining / rate) / 86_400 : nil,
            windowLabel: window.shortLabel
        )
    }

    private static func weightedRate(_ samples: ArraySlice<Sample>, decay: TimeInterval) -> Double {
        guard let last = samples.last else { return 0 }
        var weightedSum = 0.0
        var totalWeight = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            let duration = b.date.timeIntervalSince(a.date)
            guard duration > 0 else { continue }
            let segmentRate = max(0, (a.remaining - b.remaining) / duration)
            let midpointAge = max(0, last.date.timeIntervalSince(a.date) - duration / 2)
            let weight = duration * exp(-midpointAge / decay)
            weightedSum += segmentRate * weight
            totalWeight += weight
        }
        return totalWeight > 0 ? weightedSum / totalWeight : 0
    }

    private static func exhaustion(from last: Sample, rate: Double, secondsToReset: TimeInterval) -> Date? {
        if last.remaining == 0 { return last.date }
        guard rate > 0, last.remaining / rate < secondsToReset else { return nil }
        return last.date.addingTimeInterval(last.remaining / rate)
    }
}
