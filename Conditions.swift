import AppKit
import CoreWLAN
import IOKit.ps
import SystemConfiguration

struct Conditions: Equatable {
    // nil means there is no applicable hardware or no reliable reading yet.
    let pluggedIn: Bool?
    let wifiConnected: Bool?

    static func read() -> Self {
        Self(pluggedIn: externalPower(), wifiConnected: wifiLink())
    }

    private static func externalPower() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                    as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            // A fully charged or charge-limited Mac is still plugged in.
            switch data[kIOPSPowerSourceStateKey] as? String {
            case kIOPSACPowerValue: return true
            case kIOPSBatteryPowerValue: return IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() != nil
            default: return nil
            }
        }
        return nil
    }

    private static func wifiLink() -> Bool? {
        guard let wifi = CWWiFiClient.shared().interface(), let name = wifi.interfaceName else { return nil }
        guard wifi.powerOn() else { return false }
        // Test association, not the default route (VPN/Ethernet) or access to the internet.
        let key = "State:/Network/Interface/\(name)/Link"
        let link = SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any]
        return link?[kSCPropNetLinkActive as String] as? Bool ?? (wifi.rssiValue() < 0)
    }
}

@MainActor
final class ConditionMonitor {
    private var power: CFRunLoopSource?
    private var network: SCDynamicStore?
    private var pending: Task<Void, Never>?
    private let changed: (Conditions) -> Void

    init(changed: @escaping (Conditions) -> Void) {
        self.changed = changed
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        power = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<ConditionMonitor>.fromOpaque(context).takeUnretainedValue().schedule()
            }
        }, pointer)?.takeRetainedValue()
        if let power { CFRunLoopAddSource(CFRunLoopGetMain(), power, .commonModes) }

        var context = SCDynamicStoreContext(version: 0, info: pointer, retain: nil, release: nil, copyDescription: nil)
        network = SCDynamicStoreCreate(nil, "SlimBar" as CFString, { _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<ConditionMonitor>.fromOpaque(context).takeUnretainedValue().schedule()
            }
        }, &context)
        if let network {
            let patterns = ["State:/Network/Interface/[^/]+/(Link|AirPort|IPv4|IPv6)"]
            SCDynamicStoreSetNotificationKeys(network, nil, patterns as CFArray)
            SCDynamicStoreSetDispatchQueue(network, .main)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(schedule), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func schedule() {
        pending?.cancel()
        pending = Task {
            // Coalesce link transitions and wait for the new state to settle.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            changed(.read())
        }
    }

    func stop() {
        pending?.cancel()
        if let power { CFRunLoopSourceInvalidate(power) }
        if let network { SCDynamicStoreSetDispatchQueue(network, nil) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
