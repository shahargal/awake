import Foundation
import Testing
@testable import Awake

private let start = Date(timeIntervalSince1970: 1_000_000)
private func after(_ seconds: Int) -> Date { start.addingTimeInterval(TimeInterval(seconds)) }

@Test func commands() {
    #expect(Command(["on"]) == .on(seconds: nil))
    #expect(Command(["on", "--for", "4h"]) == .on(seconds: 14400))
    #expect(Command(["status", "--json"]) == .status(json: true))
    for bad in [[], ["on", "--for"], ["on", "--for", "x"], ["off", "now"], ["nope"], ["on", "4h"]] {
        #expect(Command(bad) == nil)
    }
}

@Test func durations() {
    #expect(["90s", "30m", "1h"].map(parseDuration) == [90, 1800, 3600])
    #expect(parseDuration("99h") == maxDuration)
    #expect(["", "h", "0h", "-1h", "4", "1.5h", "9223372036854775807h"].allSatisfy { parseDuration($0) == nil })
}

@Test func messages() {
    let parsed = Remote.parse("id on --for 1h")
    #expect(parsed?.request == "id")
    #expect(parsed?.command == .on(seconds: 3600))
    #expect(Remote.parse("id") == nil)
    #expect(Remote.parse("id rm -rf") == nil)
}

@Test func nothingLastsLongerThanTheLimit() {
    for seconds in [0, -5, maxDuration, 99 * 3600] {
        var activation = Activation()
        activation.start(seconds: seconds, at: start)
        #expect(activation.end(at: start) == after(maxDuration))
        #expect(activation.end(at: after(maxDuration)) == nil)
    }
}

@Test func renewalNeverShortensATimer() {
    var activation = Activation()
    activation.start(seconds: 3600, at: start)
    let renewed = activation.renew(at: start)
    #expect(renewed)
    #expect(activation.end(at: start) == after(3600))
    #expect(!activation.onlyRenewed(at: start))
    // Renewed just before the timer ends: goes on for the agents.
    let again = activation.renew(at: after(3500))
    #expect(again)
    #expect(activation.end(at: after(3601)) == after(3800))
    #expect(activation.onlyRenewed(at: after(3601)))
}

@Test func renewalEndsByItself() {
    var activation = Activation()
    _ = activation.renew(at: start)
    #expect(activation.end(at: after(299)) == after(300))
    #expect(activation.end(at: after(300)) == nil)
}

@Test func renewalsStopAtTheLimitUntilAPause() {
    var activation = Activation()
    var last = 0
    for second in stride(from: 0, to: 14 * 3600, by: 60) where activation.renew(at: after(second)) { last = second }
    #expect(last == maxDuration - 60)
    #expect(activation.end(at: after(maxDuration)) == nil)
    let afterPause = activation.renew(at: after(15 * 3600))
    #expect(afterPause)
}

@Test func stoppingRenewalsKeepsTheTimer() {
    var activation = Activation()
    activation.start(seconds: 60, at: start)
    _ = activation.renew(at: start)
    activation.stopRenewals()
    #expect(activation.end(at: start) == after(60))
}

@Test func stopEndsBoth() {
    var activation = Activation()
    activation.start(seconds: 60, at: start)
    _ = activation.renew(at: start)
    activation.stop()
    #expect(activation.end(at: start) == nil)
}
