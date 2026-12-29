import Foundation

enum Placement {
    case pinned, folded, hidden
}

enum Rule: String, CaseIterable {
    case automatic, inverse, always, never, system

    func placement(connected: Bool?) -> Placement? {
        guard let connected else { return nil }
        switch self {
        case .automatic: return connected ? .folded : .pinned
        case .inverse: return connected ? .pinned : .folded
        case .always: return .pinned
        case .never: return .hidden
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
        case .automatic: self == .battery ? "未接电源时常驻" : "未连接时常驻"
        case .inverse: self == .battery ? "接入电源时常驻" : "已连接时常驻"
        case .always: "始终显示"
        case .never: "始终隐藏"
        case .system: "交给系统管理"
        }
    }
}

// macOS 26 stores each native control's visibility in the low nibble of its
// per-host preference. Keep other bits (e.g. Wi-Fi's 0x10) exactly as found.
struct NativeVisibility {
    static let boundaryKey = "NSStatusItem Preferred Position Boundary"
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
        let boundary = defaults.integer(forKey: Self.boundaryKey)
        var success = true
        for item in Control.allCases {
            let requested = state.flatMap { item.rule.placement(connected: item.condition(in: $0)) }
            if !update(item, placement: requested, boundary: boundary) { success = false }
        }
        return success
    }

    private func update(_ item: Control, placement: Placement?, boundary: Int) -> Bool {
        let key = item.rawValue as CFString
        let positionKey = ("NSStatusItem Preferred Position " + item.rawValue) as CFString
        let backup = "restore." + item.rawValue
        let stored = CFPreferencesCopyValue(key, domain, user, host)
        guard stored == nil || stored is NSNumber else { return false }
        let current = (stored as? NSNumber)?.intValue ?? missing
        let value = current == missing ? (item == .wifi ? 18 : 2) : current
        guard [2, 8].contains(value & 0xf) else { return false }
        let position = CFPreferencesCopyValue(positionKey, domain, user, kCFPreferencesAnyHost) as? Int
        var saved = defaults.dictionary(forKey: backup) as? [String: Int]
        // A user change in System Settings supersedes our previous backup.
        if let written = saved?["written"], written != current {
            defaults.removeObject(forKey: backup)
            saved = nil
        }
        let original = saved?["original"] ?? current
        let originalPosition = saved == nil ? position : saved?["position"]
        let hidden = (value & ~0xf) | 8
        let visible = original == missing ? missing : (value & ~0xf) | 2
        let target: Int
        let destination: Int?
        switch placement {
        case .folded, .pinned:
            guard boundary > 1 else { return false }
            // AppKit measures positions from the right. Leave items on the
            // correct side alone so Command-drag ordering survives refreshes.
            if current == visible, let position, position != boundary,
               (position > boundary) == (placement == .folded) { return true }
            target = visible
            if placement == .folded {
                destination = boundary + (item == .battery ? 1 : 2)
            } else if let originalPosition, (1..<boundary).contains(originalPosition) {
                destination = originalPosition
            } else {
                destination = min(boundary - 1, item == .battery ? 201 : 243)
            }
        case .hidden:
            target = hidden
            destination = nil
        case nil:
            guard saved != nil else { return true }
            target = original
            destination = originalPosition
        }

        func write(_ next: Int) -> Bool {
            // Persist before each change so relaunch can recover an interrupted move.
            var record = ["original": original, "written": next]
            record["position"] = originalPosition
            defaults.set(record, forKey: backup)
            defaults.synchronize()
            let number: NSNumber? = next == missing ? nil : NSNumber(value: next)
            CFPreferencesSetValue(key, number, domain, user, host)
            return CFPreferencesSynchronize(domain, user, host)
        }

        // Control Center registers items asynchronously. A second move before
        // registration finishes can put an icon back in the default position.
        func waitForRegistration(_ inserted: Bool) -> Bool {
            let registeredKey = ("NSStatusItem VisibleCC " + item.rawValue) as CFString
            for _ in 0..<40 {
                CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)
                let registered = CFPreferencesCopyValue(registeredKey, domain, user, kCFPreferencesAnyHost) as? Bool == true
                let actual = CFPreferencesCopyValue(positionKey, domain, user, kCFPreferencesAnyHost) as? Int
                if registered == inserted && (inserted ? destination == nil || actual == destination : actual == nil) {
                    // AppKit can flush another position removal after the keys
                    // disappear. Allow that write to finish off the main thread.
                    if !inserted { Thread.sleep(forTimeInterval: 0.1) }
                    return true
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return false
        }

        // The system reads a position on insertion and clears it on removal.
        let moving = target != hidden && destination != position
        if current != hidden && (moving || target == hidden) {
            guard write(hidden) else { return false }
            guard waitForRegistration(false) else {
                if moving { _ = write(current) }
                return false
            }
        }
        if target != hidden && (moving || current == hidden) {
            let number = destination.map { NSNumber(value: $0) }
            CFPreferencesSetValue(positionKey, number, domain, user, kCFPreferencesAnyHost)
            let positioned = CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)
            guard write(target), positioned, waitForRegistration(true) else { return false }
        }
        if target == original && destination == originalPosition { defaults.removeObject(forKey: backup) }
        return true
    }
}
