import Foundation

/// The longest activation, also for a renewed one: nothing keeps the Mac awake for ever by mistake.
let maxDuration = 12 * 3600

/// How long one renewal lasts. Whoever renews does it more often than this, and if it dies, we stop by then.
let renewalDuration = 5 * 60

/// What keeps the Mac awake: an activation started by hand, renewals from another app while agents work, or both.
/// The later end counts, so a renewal never shortens the other one.
struct Activation: Equatable {
    private(set) var manualEnd: Date?
    private(set) var renewedEnd: Date?
    /// Start of the unbroken stretch of renewals, which is limited to `maxDuration` too.
    private var renewedSince: Date?
    private var lastRenewal: Date?

    func end(at now: Date) -> Date? {
        [manualEnd, renewedEnd].compactMap { $0 }.filter { $0 > now }.max()
    }

    /// Whether only renewals keep the Mac awake.
    func onlyRenewed(at now: Date) -> Bool {
        end(at: now) != nil && !(manualEnd.map { $0 > now } ?? false)
    }

    mutating func start(seconds: Int, at now: Date) {
        manualEnd = now.addingTimeInterval(TimeInterval(clampDuration(seconds)))
    }

    /// Returns false when the stretch has reached the limit. It starts over after a pause.
    mutating func renew(at now: Date) -> Bool {
        if lastRenewal.map({ now.timeIntervalSince($0) > TimeInterval(2 * renewalDuration) }) ?? true {
            renewedSince = now
        }
        lastRenewal = now
        let limit = (renewedSince ?? now).addingTimeInterval(TimeInterval(maxDuration))
        guard now < limit else { return false }
        renewedEnd = min(now.addingTimeInterval(TimeInterval(renewalDuration)), limit)
        return true
    }

    mutating func stopRenewals() {
        renewedEnd = nil
    }

    /// Ends both, and remembers how long the renewals have been going on.
    mutating func stop() {
        manualEnd = nil
        renewedEnd = nil
    }
}

func clampDuration(_ seconds: Int) -> Int {
    seconds <= 0 ? maxDuration : min(seconds, maxDuration)
}
