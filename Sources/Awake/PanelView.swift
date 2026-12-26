// The shell and the state tints are adapted from Burnrate's PanelChrome and AwakeButton (MIT, © 2026 Tom Weiss).
import SwiftUI

let panelWidth: CGFloat = 320
private let panelCornerRadius: CGFloat = 20

/// Violet while idle and green while active. `fill` carries white text, `ink` is for symbols and text on the panel.
private struct Tint {
    let fill: Color
    let ink: Color

    init(active: Bool, scheme: ColorScheme) {
        let dark = scheme == .dark
        if active {
            fill = Color(red: 0.10, green: 0.55, blue: 0.27)
            ink = dark ? Color(red: 0.36, green: 0.86, blue: 0.52) : fill
        } else {
            fill = Color(red: 0.46, green: 0.24, blue: 0.86)
            ink = dark ? Color(red: 0.769, green: 0.710, blue: 0.992) : Color(red: 0.427, green: 0.157, blue: 0.851)
        }
    }
}

/// The control panel: everything the app can do, in place of a menu.
struct PanelView: View {
    @ObservedObject var model: AwakeModel
    unowned let actions: AwakeActions

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var tint: Tint { Tint(active: model.isActive, scheme: scheme) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            header
            startButton
            section("Duration") {
                PillPicker(values: durationPresets, selection: model.defaultDuration, tint: tint.fill,
                           title: durationPill, help: durationTitle, select: actions.setDefaultDuration)
            }
            toggles
            section("Battery threshold", caption: "On battery at or below this charge, Awake stops.") {
                PillPicker(values: batteryThresholds, selection: model.batteryThreshold, tint: tint.fill,
                           title: thresholdPill,
                           help: { $0 == 0 ? "No battery threshold" : "Stop at \($0)%" },
                           select: actions.setBatteryThreshold)
            }
            footer
        }
        .padding(16)
        .frame(width: panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                shape.fill(.thickMaterial)
            }
        }
        .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .clipShape(shape)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: model.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(tint.ink)
                .frame(width: 54, height: 54)
                .background(Circle().fill(tint.ink.opacity(model.isActive ? 0.22 : 0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Awake")
                    .font(.system(size: 20, weight: .bold))
                Text(model.statusText)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(model.isActive ? tint.ink : Color.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var startButton: some View {
        Button(action: actions.toggleActivation) {
            Label(model.isActive ? "Stop" : "Start", systemImage: model.isActive ? "stop.fill" : "play.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Capsule().fill(tint.fill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var toggles: some View {
        // Without the sudoers rule the setting cannot be turned on, but a setting that is on can still be turned off.
        let missingRule = model.sleepRuleInstalled == false
        return VStack(spacing: 0) {
            row("laptopcomputer", "Keep awake with lid closed",
                missingRule ? "Unavailable: the sudoers rule is missing. See Welcome…" : "Mind the heat in a bag.",
                warning: missingRule, disabled: missingRule && !model.lidClosed,
                isOn: model.lidClosed, set: actions.setLidClosed)
            divider
            row("display", "Allow display sleep", "The screen may turn off.",
                isOn: model.allowDisplaySleep, set: actions.setAllowDisplaySleep)
            divider
            row("sparkles", "Keep awake while agents work", "Asked for by Herdr, 5 minutes at a time.",
                isOn: model.agents, set: actions.setAgents)
            divider
            row("power", "Start at login",
                model.login == .requiresApproval ? "Waiting for your approval in Login Items."
                    : "Ready after you log in.",
                warning: model.login == .requiresApproval,
                isOn: model.login == .enabled, set: { _ in actions.toggleStartAtLogin() })
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var divider: some View {
        Divider().padding(.leading, 42)
    }

    private func row(_ symbol: String, _ title: String, _ caption: String, warning: Bool = false,
                     disabled: Bool = false, isOn: Bool, set: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isOn && !disabled ? tint.ink : Color.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(warning ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle(title, isOn: Binding(get: { isOn }, set: set))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(tint.fill)
                .disabled(disabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func section(_ title: String, caption: String? = nil,
                         @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
            if let caption {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Welcome…", action: actions.showWelcome)
            Spacer()
            Button("Quit", action: actions.quit)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}
