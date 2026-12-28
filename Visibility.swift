import Foundation

enum Rule: String, CaseIterable {
    case automatic, inverse, always, never, system

    func visible(connected: Bool?) -> Bool? {
        guard let connected else { return nil }
        switch self {
        case .automatic: return !connected
        case .inverse: return connected
        case .always: return true
        case .never: return false
        case .system: return nil
        }
    }
}

enum Control: String, CaseIterable {
    case battery = "Battery", wifi = "WiFi"

    var title: String { self == .battery ? "电池" : "Wi-Fi" }
    var key: String { "rule." + rawValue }
    var rule: Rule {
        get { UserDefaults.standard.string(forKey: key).flatMap(Rule.init) ?? .automatic }
        nonmutating set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    func condition(in state: Conditions) -> Bool? {
        self == .battery ? state.pluggedIn : state.wifiConnected
    }

    func label(for rule: Rule) -> String {
        switch rule {
        case .automatic: self == .battery ? "拔掉电源时显示" : "未连接时显示"
        case .inverse: self == .battery ? "接入电源时显示" : "已连接时显示"
        case .always: "始终显示"
        case .never: "始终隐藏"
        case .system: "交给系统管理"
        }
    }
}

// macOS 26 stores each native control's visibility in the low nibble of its
// per-host preference. Keep other bits (e.g. Wi-Fi's 0x10) exactly as found.
struct NativeVisibility {
    private let domain = "com.apple.controlcenter" as CFString
    private let user = kCFPreferencesCurrentUser
    private let host = kCFPreferencesCurrentHost
    private let defaults = UserDefaults.standard
    private let missing = -1  // The default is visible when the key is absent.

    func apply(_ state: Conditions?) -> Bool {
        // Never assume this undocumented format on a different macOS release.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 else { return false }
        guard CFPreferencesSynchronize(domain, user, host),
              CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)
        else { return false }
        var success = true
        for item in Control.allCases {
            let requested = state.flatMap { item.rule.visible(connected: item.condition(in: $0)) }
            if !update(item, visible: requested) { success = false }
        }
        return success
    }

    private func update(_ item: Control, visible: Bool?) -> Bool {
        let key = item.rawValue as CFString
        let backup = "restore." + item.rawValue
        let stored = CFPreferencesCopyValue(key, domain, user, host)
        guard stored == nil || stored is NSNumber else { return false }
        let current = (stored as? NSNumber)?.intValue ?? missing
        let saved = defaults.dictionary(forKey: backup) as? [String: Int]
        // A user change in System Settings supersedes our previous backup.
        let owned = saved?["written"] == current
        if !owned, saved != nil { defaults.removeObject(forKey: backup) }
        let original = owned ? (saved?["original"] ?? current) : current
        let positionKey = ("NSStatusItem Preferred Position " + item.rawValue) as CFString
        var record = owned ? saved ?? [:] : [:]
        let target: Int
        if let visible {
            let value = current == missing ? (item == .wifi ? 18 : 2) : current
            guard [2, 8].contains(value & 0xf) else { return false }
            guard (value & 0xf == 2) != visible else { return true }
            let newValue = (value & ~0xf) | (visible ? 2 : 8)
            target = visible && original == missing ? missing : newValue
        } else {
            guard owned else { return true }
            target = original
        }
        // Control Center forgets an item's position when it disappears.
        // Supply its last position before making it visible, including on exit.
        if target == missing || target & 0xf == 2 {
            if let position = record["position"] {
                CFPreferencesSetValue(positionKey, NSNumber(value: position), domain, user, kCFPreferencesAnyHost)
                guard CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost) else { return false }
            }
        } else {
            record["position"] = CFPreferencesCopyValue(positionKey, domain, user, kCFPreferencesAnyHost) as? Int
        }
        if visible != nil {
            // Persist first so a subsequent launch can recover after a crash.
            record["original"] = original
            record["written"] = target
            defaults.set(record, forKey: backup)
            defaults.synchronize()
        }
        let next: NSNumber? = target == missing ? nil : NSNumber(value: target)
        CFPreferencesSetValue(key, next, domain, user, host)
        guard CFPreferencesSynchronize(domain, user, host) else { return false }
        if target == original { defaults.removeObject(forKey: backup) }
        return true
    }
}
