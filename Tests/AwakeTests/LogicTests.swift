import Testing
@testable import Awake
import CoreGraphics

@Test(arguments: durationPresets, [false, true])
func caffeinate(seconds: Int, allowDisplaySleep: Bool) {
    let arguments = caffeinateArguments(seconds: seconds, allowDisplaySleep: allowDisplaySleep, pid: 42)
    let flags = [allowDisplaySleep ? "-i" : "-di", "-w", "42"]
    #expect(arguments == flags + ["-t", "\(seconds)"])
}

@Test func presets() {
    #expect(durationPresets.map(durationTitle) == ["5 min", "15 min", "30 min", "1 h", "2 h", "5 h", "12 h"])
}

@Test func pills() {
    #expect(durationPresets.map(durationPill) == ["5m", "15m", "30m", "1h", "2h", "5h", "12h"])
    #expect(batteryThresholds.map(thresholdPill) == ["Off", "10%", "20%", "30%", "50%"])
}

@Test func status() {
    #expect(statusLine(active: false, secondsLeft: nil) == "Off")
    #expect(statusLine(active: false, secondsLeft: 100) == "Off")
    #expect(statusLine(active: false, secondsLeft: nil, agents: true) == "On while agents work")
    #expect(statusLine(active: true, secondsLeft: 200, agents: true, onlyAgents: true) == "Awake · agents working")
    #expect(statusLine(active: true, secondsLeft: 60, agents: true) == "Awake · 1m left")
    #expect(statusLine(active: true, secondsLeft: -1) == "Awake · 1s left")
    #expect(statusLine(active: true, secondsLeft: 59) == "Awake · 59s left")
    #expect(statusLine(active: true, secondsLeft: 60) == "Awake · 1m left")
    #expect(statusLine(active: true, secondsLeft: 2520) == "Awake · 42m left")
    #expect(statusLine(active: true, secondsLeft: 2460.5) == "Awake · 42m left")
    #expect(statusLine(active: true, secondsLeft: 3599.5) == "Awake · 1h left")
    #expect(statusLine(active: true, secondsLeft: 5400) == "Awake · 1h 30m left")
}

@Test func batteryBelowAtAndAboveThreshold() {
    #expect(batteryBlocks(onBattery: true, charge: 19, threshold: 20))
    #expect(batteryBlocks(onBattery: true, charge: 20, threshold: 20))
    #expect(!batteryBlocks(onBattery: true, charge: 21, threshold: 20))
}

@Test func batteryIgnoredOnACWhenOffOrAbsent() {
    #expect(!batteryBlocks(onBattery: false, charge: 5, threshold: 20))
    #expect(!batteryBlocks(onBattery: true, charge: 0, threshold: 0))
    #expect(!batteryBlocks(onBattery: true, charge: nil, threshold: 20))
}

@Test func sleepDisabled() {
    #expect(parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t1\n"))
    #expect(!parseSleepDisabled("System-wide power settings:\n SleepDisabled\t\t0\n"))
    #expect(!parseSleepDisabled(" sleep                1\n"))
}

@Test func sleepRuleListing() {
    let listing = "User a may run the following commands on b:\n    (ALL) ALL\n    \(sleepRuleCommands)\n"
    #expect(parseSleepRule(listing))
    #expect(!parseSleepRule("    (ALL) ALL\n"))
    #expect(!parseSleepRule("    (root) NOPASSWD: /usr/bin/pmset -a disablesleep 0\n"))
    #expect(!parseSleepRule("    \(sleepRuleCommands), /bin/sh\n"))
    #expect(!parseSleepRule("sudo: a password is required"))
}

private let notched = ScreenGeometry(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), rightOfNotch: 848)

private func visibility(x: Double, y: Double, onScreen: Bool = true, autoHides: Bool = false,
                        itemVisible: Bool = true) -> IconVisibility {
    iconVisibility(itemVisible: itemVisible, window: CGRect(x: x, y: y, width: 38, height: 33), onScreen: onScreen,
                   screens: [notched], menuBarAutoHides: autoHides)
}

@Test func iconInTheMenuBar() {
    #expect(visibility(x: 1227, y: 949) == .visible)
    #expect(visibility(x: 1227, y: 949, onScreen: false) == .hidden)
    #expect(visibility(x: 1227, y: 949, itemVisible: false) == .hidden)
}

@Test func iconBehindTheNotch() {
    #expect(visibility(x: 518, y: 982, onScreen: false, autoHides: true) == .behindNotch)
    #expect(visibility(x: 839, y: 949) == .behindNotch)
}

@Test func iconWithTheMenuBarAway() {
    #expect(visibility(x: 1227, y: 982, onScreen: false, autoHides: true) == .visible)
    #expect(visibility(x: 1227, y: 982, onScreen: false) == .hidden)
}

@Test func iconOffEveryScreen() {
    #expect(visibility(x: -100, y: 949) == .hidden)
    #expect(visibility(x: 0, y: -33) == .hidden)
    #expect(iconVisibility(itemVisible: true, window: nil, onScreen: false, screens: [notched],
                           menuBarAutoHides: false) == .hidden)
}

private let panelScreens = [
    PanelScreen(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949), rightOfNotch: 848),
    PanelScreen(frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055), rightOfNotch: nil),
]

private func anchor(_ icon: CGRect?, main: Int = 0) -> CGPoint {
    panelTopLeft(width: 320, icon: icon, screens: panelScreens, main: main)
}

@Test func panelUnderTheIcon() {
    #expect(anchor(CGRect(x: 1000, y: 949, width: 38, height: 33)) == CGPoint(x: 859, y: 943))
    #expect(anchor(CGRect(x: 2000, y: 1055, width: 38, height: 25)) == CGPoint(x: 1859, y: 1049))
}

@Test func panelStaysOnScreen() {
    #expect(anchor(CGRect(x: 1470, y: 949, width: 38, height: 33)) == CGPoint(x: 1184, y: 943))
}

@Test func panelWithTheMenuBarAway() {
    var screens = panelScreens
    screens[0].visibleFrame = screens[0].frame
    let icon = CGRect(x: 1000, y: 982, width: 38, height: 33)
    #expect(panelTopLeft(width: 320, icon: icon, screens: screens, main: 0) == CGPoint(x: 859, y: 976))
}

@Test func panelWithoutAnIcon() {
    let corner = CGPoint(x: 1184, y: 943)
    #expect(anchor(nil) == corner)
    #expect(anchor(CGRect(x: 518, y: 982, width: 38, height: 33)) == corner)
    #expect(anchor(CGRect(x: -100, y: 949, width: 38, height: 33)) == corner)
    #expect(anchor(nil, main: 1) == CGPoint(x: 3104, y: 1049))
}
