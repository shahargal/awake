import AppKit
import os
import ServiceManagement

private let log = Logger(subsystem: "com.ofirgall.awake", category: "onboarding")

/// Names the status item, so that macOS keeps its position under a key we know.
private let statusItemName = "awake"

private enum Key {
    static let defaultDuration = "defaultDuration"
    static let allowDisplaySleep = "allowDisplaySleep"
    static let lidClosed = "lidClosed"
    static let batteryThreshold = "batteryThreshold"
    static let agents = "keepAwakeWhileAgentsWork"
    static let welcomeShown = "welcomeShown"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private let caffeinate = Caffeinate()
    private let battery = Battery()
    private var sleepSwitch = SleepSwitch()
    private let model = AwakeModel()
    private var statusItem: NSStatusItem!
    private var activation = Activation()
    /// End of the running activation, nil if there is none.
    private var endDate: Date?
    /// Why the last command was refused, or why we stopped by ourselves.
    private var reason: String?
    private var lastRequest: String?
    private var agentsAllowed: Bool {
        get { defaults.bool(forKey: Key.agents) }
        set { defaults.set(newValue, forKey: Key.agents) }
    }
    private var endTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private lazy var welcome = WelcomeWindow(model: model, actions: self)
    private lazy var panel = ControlPanel(model: model, actions: self) { [weak self] in
        self?.statusItem.button?.window
    }
    private var iconCheck: Timer?
    /// When we created the status item. macOS takes a moment to place it.
    private var statusItemCreated = Date.distantPast
    /// The window opens by itself for a hidden icon only once per launch.
    private var reportedHiddenIcon = false
    private var lastIconReport = ""
    private var checkingSleepRule = false

    private var isActive: Bool { caffeinate.isRunning }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Key.defaultDuration: maxDuration, Key.batteryThreshold: 20])
        handleSignals()

        // Before anything else: a crash may have left system sleep disabled.
        if let error = sleepSwitch.reset() {
            showAlert("System sleep is still disabled", "Awake could not restore it.\n\n\(error)")
        }

        makeStatusItem()
        refreshState()

        caffeinate.onExit = { [weak self] in self?.caffeinateEnded() }
        battery.onChange = { [weak self] in self?.checkBattery() }
        battery.startMonitoring()
        DistributedNotificationCenter.default().addObserver(
            forName: Remote.notification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let message = notification.object as? String else { return }
            MainActor.assumeIsolated { self?.commandReceived(message) }
        }
        activationChanged()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        scheduleIconCheck()
        if !defaults.bool(forKey: Key.welcomeShown) {
            defaults.set(true, forKey: Key.welcomeShown)
            showWelcome()
        }

        // For testing from a terminal: open -a Awake --args --activate
        if CommandLine.arguments.contains("--activate") {
            activate(seconds: defaults.integer(forKey: Key.defaultDuration))
        }
        // For testing from a terminal: open -a Awake --args --panel
        if CommandLine.arguments.contains("--panel") {
            // macOS places the icon a moment after we create it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { self?.panel.show() }
            }
        }
    }

    /// Opening Awake again while it runs (Finder, Raycast, `open -a`) shows the welcome window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWelcome()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        caffeinate.stop()
        Remote.clear()
        if let error = sleepSwitch.restore() {
            // The run loop is about to end, so this alert cannot be deferred.
            runAlert("System sleep is still disabled", "Awake could not restore it.\n\n\(error)")
        }
    }

    /// `kill` and `pkill` skip `applicationWillTerminate`, so restore sleep here too.
    private func handleSignals() {
        for number in [SIGTERM, SIGINT] {
            // A no-op handler and not SIG_IGN, which `caffeinate` would inherit and then ignore `terminate()`.
            signal(number) { _ in }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.caffeinate.stop()
                    Remote.clear()
                    _ = self?.sleepSwitch.restore()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Activation

    /// Starts an activation by hand. Returns why it did not.
    private func start(seconds: Int) -> String? {
        if let refusal = batteryRefusal() { return refusal }
        activation.start(seconds: seconds, at: Date())
        return applyActivation()
    }

    /// As `start`, for the menu bar, which has no other place for the error.
    private func activate(seconds: Int) {
        reason = start(seconds: seconds)
        shareState()
        if let reason { showAlert("Awake did not activate", reason) }
    }

    /// Keeps awake a little longer for another app. Returns why it did not.
    private func renew() -> String? {
        guard agentsAllowed else { return "\"While agents work\" is off." }
        if let refusal = batteryRefusal() { return refusal }
        guard activation.renew(at: Date()) else { return "Agents have kept the Mac awake for 12 hours without a pause." }
        return applyActivation()
    }

    private func batteryRefusal() -> String? {
        let threshold = defaults.integer(forKey: Key.batteryThreshold)
        return battery.blocks(threshold: threshold) ? "The Mac is on battery, at or below the \(threshold)% limit." : nil
    }

    /// Runs `caffeinate` until the end of `activation`. Returns why it could not.
    private func applyActivation() -> String? {
        let now = Date()
        guard let end = activation.end(at: now) else {
            deactivate()
            return nil
        }
        if let error = startCaffeinate(seconds: max(1, Int(end.timeIntervalSince(now).rounded(.up)))) {
            deactivate()
            return error
        }
        schedule(end: end)
        activationChanged()
        if defaults.bool(forKey: Key.lidClosed), !sleepSwitch.holdsSleep {
            disableSystemSleep()
        }
        return nil
    }

    /// Ends the activation, for `reason` if it was not asked for. Renewals can start a new one.
    private func deactivate(reason: String? = nil) {
        activation.stop()
        caffeinate.stop()
        schedule(end: nil)
        if let reason { self.reason = reason }
        activationChanged()
        restoreSystemSleep()
    }

    /// Off by hand: renewals stop too, or they would turn it on again.
    private func turnOff() {
        agentsAllowed = false
        reason = nil
        deactivate()
    }

    private func activationChanged() {
        model.setActivation(isActive, end: endDate, agents: agentsAllowed, onlyAgents: activation.onlyRenewed(at: Date()))
        updateIcon()
        shareState()
    }

    /// Tells other programs. See `SharedState`.
    private func shareState() {
        Remote.write(SharedState(
            pid: ProcessInfo.processInfo.processIdentifier, active: isActive, until: endDate?.timeIntervalSince1970,
            onlyAgents: activation.onlyRenewed(at: Date()), agents: agentsAllowed, reason: reason, request: lastRequest))
    }

    private func commandReceived(_ message: String) {
        guard let (request, command) = Remote.parse(message) else { return }
        lastRequest = request
        reason = nil
        switch command {
        case .on(let seconds): reason = start(seconds: seconds ?? defaults.integer(forKey: Key.defaultDuration))
        case .off: turnOff()
        case .toggle:
            if isActive { turnOff() } else { reason = start(seconds: defaults.integer(forKey: Key.defaultDuration)) }
        case .agents: agentsAllowed = true
        case .renew: reason = renew()
        case .status: break
        }
        activationChanged()
    }

    /// We end an activation ourselves: `caffeinate -t` drops its assertion on time, but its process can exit
    /// several seconds late.
    private func schedule(end: Date?) {
        endTimer?.invalidate()
        endTimer = nil
        endDate = end
        guard let end else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.deactivate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        endTimer = timer
    }

    /// Returns the error message on failure.
    private func startCaffeinate(seconds: Int) -> String? {
        do {
            try caffeinate.start(seconds: seconds, allowDisplaySleep: defaults.bool(forKey: Key.allowDisplaySleep))
            return nil
        } catch {
            return "Awake could not start caffeinate: \(error.localizedDescription)"
        }
    }

    private func disableSystemSleep() {
        if let error = sleepSwitch.disable() {
            showAlert("Lid-closed mode is unavailable",
                      "The Mac stays awake only while the lid is open. See the README for the sudoers rule.\n\n\(error)")
        }
    }

    private func restoreSystemSleep() {
        if let error = sleepSwitch.restore() {
            showAlert("System sleep is still disabled", "Awake could not restore it.\n\n\(error)")
        }
    }

    /// Its time ran out a moment before our timer, or something killed it.
    private func caffeinateEnded() {
        let early = endDate.map { $0.timeIntervalSinceNow > 5 } ?? false
        deactivate(reason: early ? "caffeinate was stopped." : nil)
    }

    private func checkBattery() {
        if isActive, let refusal = batteryRefusal() {
            deactivate(reason: refusal)
        }
    }

    // MARK: - Status item

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Name it before it replaces an old item: releasing that one erases the saved position of the name.
        item.autosaveName = statusItemName
        statusItem = item
        statusItemCreated = Date()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(iconClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()
    }

    /// Reads where the icon is, and logs it when that changes.
    private func currentIconVisibility() -> IconVisibility {
        let window = statusItem.button?.window
        let onScreen = window?.occlusionState.contains(.visible) ?? false
        let screens = NSScreen.screens.map {
            ScreenGeometry(frame: $0.frame, rightOfNotch: $0.auxiliaryTopRightArea?.minX)
        }
        let autoHides = defaults.bool(forKey: "_HIHideMenuBar")
        let visibility = iconVisibility(
            itemVisible: statusItem.isVisible, window: window?.frame, onScreen: onScreen, screens: screens,
            menuBarAutoHides: autoHides)
        let report = "icon \(visibility.rawValue): isVisible=\(statusItem.isVisible) "
            + "frame=\(window.map { NSStringFromRect($0.frame) } ?? "nil") occlusionVisible=\(onScreen) "
            + "menuBarAutoHides=\(autoHides) screens="
            + screens.map { "\(NSStringFromRect($0.frame)) rightOfNotch=\($0.rightOfNotch ?? -1)" }.joined(separator: ", ")
        if report != lastIconReport {
            lastIconReport = report
            log.notice("\(report, privacy: .public)")
        }
        return visibility
    }

    /// macOS places the item a moment after we create it, so look a few seconds later.
    private func scheduleIconCheck() {
        iconCheck?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIcon() }
        }
        RunLoop.main.add(timer, forMode: .common)
        iconCheck = timer
    }

    private func checkIcon() {
        // Nothing is on screen while it is locked or asleep, so the answer would mean nothing.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true || CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            scheduleIconCheck()
            return
        }
        guard currentIconVisibility() != .visible, !reportedHiddenIcon else { return }
        reportedHiddenIcon = true
        showWelcome()
    }

    @objc private func screensChanged() {
        scheduleIconCheck()
    }

    private func updateIcon() {
        let image = NSImage(systemSymbolName: isActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                            accessibilityDescription: isActive ? "Awake: active" : "Awake: inactive")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    @objc private func iconClicked() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            panel.toggle()
        } else {
            panel.close()
            toggleActivation()
        }
    }

    // MARK: - State

    /// `sudo` can take a moment, so it runs off the main thread and the window catches up.
    private func checkSleepRule() {
        guard !checkingSleepRule else { return }
        checkingSleepRule = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let installed = hasSleepRule()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.checkingSleepRule = false
                    if self.model.sleepRuleInstalled != installed {
                        self.model.set(\.sleepRuleInstalled, installed)
                        log.notice("lid-closed permission installed=\(installed)")
                    }
                }
            }
        }
    }

    // MARK: - Alerts

    /// Shows the alert after the current work is done. It goes through the run loop rather than the main dispatch
    /// queue, so that timer ends and signals are still handled while the alert is open.
    private func showAlert(_ title: String, _ text: String) {
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.runAlert(title, text) }
        }
    }

    private func runAlert(_ title: String, _ text: String) {
        // The floating panel would cover the alert.
        panel.close()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// Everything the control panel and the welcome window do.
extension AppDelegate: AwakeActions {
    func refreshState() {
        checkSleepRule()
        model.set(\.defaultDuration, defaults.integer(forKey: Key.defaultDuration))
        model.set(\.allowDisplaySleep, defaults.bool(forKey: Key.allowDisplaySleep))
        model.set(\.lidClosed, defaults.bool(forKey: Key.lidClosed))
        model.set(\.batteryThreshold, defaults.integer(forKey: Key.batteryThreshold))
        model.set(\.login, SMAppService.mainApp.status)
        model.set(\.menuBarAutoHides, defaults.bool(forKey: "_HIHideMenuBar"))
        model.set(\.icon, Date().timeIntervalSince(statusItemCreated) < 2.5 ? nil : currentIconVisibility())
    }

    func toggleActivation() {
        if isActive {
            turnOff()
        } else {
            activate(seconds: defaults.integer(forKey: Key.defaultDuration))
        }
    }

    func setDefaultDuration(_ seconds: Int) {
        defaults.set(seconds, forKey: Key.defaultDuration)
        model.set(\.defaultDuration, seconds)
        // A running activation restarts with the new duration.
        if isActive && !activation.onlyRenewed(at: Date()) { activate(seconds: seconds) }
    }

    func setAgents(_ allowed: Bool) {
        agentsAllowed = allowed
        if !allowed {
            activation.stopRenewals()
            if isActive { reason = applyActivation() }
        }
        activationChanged()
    }

    func setAllowDisplaySleep(_ allowed: Bool) {
        defaults.set(allowed, forKey: Key.allowDisplaySleep)
        model.set(\.allowDisplaySleep, allowed)
        // Restart with the time that is left, so the change applies to the running activation.
        if isActive, let error = applyActivation() { showAlert("Awake stopped", error) }
    }

    func showWelcome() {
        panel.close()
        welcome.show()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    func setLidClosed(_ enabled: Bool) {
        defaults.set(enabled, forKey: Key.lidClosed)
        model.set(\.lidClosed, enabled)
        if isActive {
            if enabled {
                disableSystemSleep()
            } else {
                restoreSystemSleep()
            }
        }
    }

    func setBatteryThreshold(_ percent: Int) {
        defaults.set(percent, forKey: Key.batteryThreshold)
        model.set(\.batteryThreshold, percent)
        checkBattery()
    }

    func toggleStartAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            showAlert("Could not change the login item", error.localizedDescription)
        }
        model.set(\.login, service.status)
    }

    func openMenuBarSettings() {
        // The pane is called Menu Bar since macOS 26, and still has the Control Center identifier.
        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Asks for the rightmost free position, which pushes another item off instead of ours.
    func moveIconRight() {
        NSStatusBar.system.removeStatusItem(statusItem)
        let position = "NSStatusItem Preferred Position \(statusItemName)"
        defaults.set(0, forKey: position)
        makeStatusItem()
        // Saved again for the next launch, after the old item is gone.
        DispatchQueue.main.async { [defaults] in defaults.set(0, forKey: position) }
        log.notice("asked for the rightmost position")
    }
}
