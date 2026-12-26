import CoreGraphics

// Pure decisions, kept free of AppKit and system calls so they can be unit-tested.

/// Duration presets of the menu, in seconds. The last is the longest there is.
let durationPresets = [5 * 60, 15 * 60, 30 * 60, 3600, 2 * 3600, 5 * 3600, maxDuration]

/// Battery threshold choices in percent. 0 means off.
let batteryThresholds = [0, 10, 20, 30, 50]

func durationTitle(_ seconds: Int) -> String {
    if seconds % 3600 == 0 { return "\(seconds / 3600) h" }
    return "\(seconds / 60) min"
}

/// Short label of a duration preset, for the panel's pills.
func durationPill(_ seconds: Int) -> String {
    if seconds % 3600 == 0 { return "\(seconds / 3600)h" }
    return "\(seconds / 60)m"
}

func thresholdPill(_ percent: Int) -> String {
    percent == 0 ? "Off" : "\(percent)%"
}

/// The panel's status line. `agents`: renewals are allowed; `onlyAgents`: they alone keep the Mac awake, and their
/// time left says nothing, as they go on.
func statusLine(active: Bool, secondsLeft: Double?, agents: Bool = false, onlyAgents: Bool = false) -> String {
    guard active, let secondsLeft else { return agents ? "On while agents work" : "Off" }
    if onlyAgents { return "Awake · agents working" }
    let seconds = max(1, Int(secondsLeft.rounded(.up)))
    if seconds < 60 { return "Awake · \(seconds)s left" }
    let minutes = (seconds + 59) / 60
    if minutes < 60 { return "Awake · \(minutes)m left" }
    let rest = minutes % 60
    return "Awake · \(minutes / 60)h\(rest == 0 ? "" : " \(rest)m") left"
}

/// `-w` ties the assertion to our process, so macOS drops it even if we are killed.
func caffeinateArguments(seconds: Int, allowDisplaySleep: Bool, pid: Int32) -> [String] {
    var arguments = [allowDisplaySleep ? "-i" : "-di", "-w", String(pid)]
    if seconds > 0 {
        arguments += ["-t", String(seconds)]
    }
    return arguments
}

/// Whether the battery forbids an activation. `charge` is nil on a Mac without a battery.
func batteryBlocks(onBattery: Bool, charge: Int?, threshold: Int) -> Bool {
    guard threshold > 0, onBattery, let charge else { return false }
    return charge <= threshold
}

/// Reads `SleepDisabled` from the output of `pmset -g`.
func parseSleepDisabled(_ pmsetOutput: String) -> Bool {
    pmsetOutput.split(separator: "\n").contains { line in
        line.split(whereSeparator: \.isWhitespace) == ["SleepDisabled", "1"]
    }
}

/// The only commands Awake runs as root, as the sudoers rule names them.
let sleepRuleCommands = "(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"

/// The line that belongs in `/etc/sudoers.d/awake-pmset`.
func sleepRule(user: String) -> String {
    "\(user) ALL=\(sleepRuleCommands)"
}

/// Whether the output of `sudo -n -l` lists exactly our rule.
func parseSleepRule(_ sudoListing: String) -> Bool {
    sudoListing.split(separator: "\n").contains { line in
        line.split(whereSeparator: \.isWhitespace).joined(separator: " ") == sleepRuleCommands
    }
}

/// Where the menu-bar icon ended up.
enum IconVisibility: String {
    case visible
    /// The menu bar ran out of room, so the icon is under or left of the notch, where macOS does not draw it.
    case behindNotch
    /// macOS does not show it for another reason, such as "Allow in the Menu Bar" being off.
    case hidden
}

struct ScreenGeometry {
    var frame: CGRect
    /// Left edge of the menu-bar area right of the notch, nil without a notch.
    var rightOfNotch: CGFloat?
}

/// Judges the frame of the status item's window. With the menu bar away (auto-hide, full screen) the window sits
/// just above its screen and is occluded, so only its horizontal position says something then.
func iconVisibility(itemVisible: Bool, window: CGRect?, onScreen: Bool, screens: [ScreenGeometry],
                    menuBarAutoHides: Bool) -> IconVisibility {
    guard itemVisible, let window, window.width > 0 else { return .hidden }
    // The window belongs to the screen whose top edge it touches, from below or from above.
    guard let screen = screens.first(where: {
        window.midX >= $0.frame.minX && window.midX <= $0.frame.maxX
            && window.minY <= $0.frame.maxY + 1 && window.maxY >= $0.frame.maxY - 1
    }) else { return .hidden }
    if let edge = screen.rightOfNotch, window.minX < edge { return .behindNotch }
    if window.minY >= screen.frame.maxY - 1 { return menuBarAutoHides ? .visible : .hidden }
    return onScreen ? .visible : .hidden
}

struct PanelScreen {
    var frame: CGRect
    /// The frame without the menu bar and the Dock.
    var visibleFrame: CGRect
    /// Left edge of the menu-bar area right of the notch, nil without a notch.
    var rightOfNotch: CGFloat?
}

/// Where the top-left corner of the control panel goes: centered under the icon, or in the top-right corner of the
/// `main` screen if the icon is not drawn anywhere (no window, off every screen or behind the notch).
func panelTopLeft(width: CGFloat, icon: CGRect?, screens: [PanelScreen], main: Int,
                  gap: CGFloat = 6, margin: CGFloat = 8) -> CGPoint {
    // As in `iconVisibility`: the icon's window touches the top edge of its screen, from below or from above.
    if let icon, icon.width > 0, let screen = screens.first(where: {
        icon.midX >= $0.frame.minX && icon.midX <= $0.frame.maxX
            && icon.minY <= $0.frame.maxY + 1 && icon.maxY >= $0.frame.maxY - 1
    }), icon.minX >= (screen.rightOfNotch ?? screen.frame.minX) {
        let visible = screen.visibleFrame
        let x = min(max(icon.midX - width / 2, visible.minX + margin), visible.maxX - width - margin)
        // A menu bar that hides itself leaves the icon above the screen.
        return CGPoint(x: x.rounded(), y: min(icon.minY, visible.maxY) - gap)
    }
    guard screens.indices.contains(main) else { return .zero }
    let visible = screens[main].visibleFrame
    return CGPoint(x: visible.maxX - width - margin, y: visible.maxY - gap)
}
