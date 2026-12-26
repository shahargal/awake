import Foundation
import IOKit.ps

/// Reads the power source and reports its changes, without polling.
@MainActor
final class Battery {
    var onChange: () -> Void = {}
    private var source: CFRunLoopSource?

    /// For testing: `open -a Awake --args --fake-battery 15` acts as on battery with that charge.
    private let fakeCharge: Int? = CommandLine.arguments.firstIndex(of: "--fake-battery")
        .flatMap { CommandLine.arguments.dropFirst($0 + 1).first }.flatMap(Int.init)

    func startMonitoring() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let battery = Unmanaged<Battery>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { battery.onChange() }
        }, context)?.takeRetainedValue()
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    func blocks(threshold: Int) -> Bool {
        if let fakeCharge { return batteryBlocks(onBattery: true, charge: fakeCharge, threshold: threshold) }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        let onBattery = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
        var charge: Int?
        for item in list {
            guard let description = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            charge = current * 100 / max
        }
        return batteryBlocks(onBattery: onBattery, charge: charge, threshold: threshold)
    }
}
