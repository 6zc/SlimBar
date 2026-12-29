import AppKit
import SwiftUI

@main
@MainActor
final class SlimBar: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var state = Conditions.read()
    @Published private(set) var expanded = false
    @Published private(set) var applied = true
    @Published private(set) var misplaced = false
    @Published var autoHide = !UserDefaults.standard.bool(forKey: "keepOpen") {
        didSet {
            UserDefaults.standard.set(!autoHide, forKey: "keepOpen")
            scheduleCollapse()
        }
    }

    private let visibilityQueue = DispatchQueue(label: "io.github.6zc.SlimBar.visibility")
    private var monitor: ConditionMonitor?
    private var control: NSStatusItem!
    private var divider: NSStatusItem!
    private let hiddenZone = HiddenZone()
    private var settings: NSWindow?
    private var collapse: Task<Void, Never>?
    private var editing = false

    static func main() {
        let app = NSApplication.shared
        let delegate = SlimBar()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Start near the system controls. AppKit remembers subsequent Command-drags.
        let screen = NSScreen.main
        let width = screen?.auxiliaryTopRightArea?.width ?? screen?.frame.width ?? 800
        control = makeItem("SlimBar", position: 280)
        let dots = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for x: CGFloat in [0, 6, 12] {
                NSBezierPath(ovalIn: NSRect(x: x, y: 6, width: 4, height: 4)).fill()
            }
            return true
        }
        dots.isTemplate = true
        control.button?.image = dots
        control.button?.target = self
        control.button?.action = #selector(clicked)
        control.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        divider = makeItem("Boundary", position: min(460, max(324, Int(width * 0.61))))
        divider.button?.isTransparent = true
        divider.button?.isEnabled = false
        divider.button?.setAccessibilityElement(false)
        divider.isVisible = true
        setExpanded(false)
        refresh(state)
        monitor = ConditionMonitor { [weak self] state in self?.refresh(state) }
    }

    private func makeItem(_ name: String, position: Int) -> NSStatusItem {
        let defaults = UserDefaults.standard
        let key = "NSStatusItem Preferred Position " + name
        if defaults.object(forKey: key) == nil { defaults.set(position, forKey: key) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = name
        return item
    }

    private func refresh(_ newState: Conditions) {
        state = newState
        visibilityQueue.async {
            let success = NativeVisibility().apply(newState)
            DispatchQueue.main.async { self.applied = success }
        }
    }

    func setRule(_ rule: Rule, for item: Control) {
        item.rule = rule
        refresh(.read())
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showSettings()
        } else {
            setExpanded(!expanded)
        }
    }

    func setExpanded(_ value: Bool) {
        let defaults = UserDefaults.standard
        let key = NativeVisibility.boundaryKey
        let position = defaults.integer(forKey: key)
        // AppKit measures positions from the right edge. Keep the button reachable.
        if !value, expanded, position > 0,
           defaults.integer(forKey: "NSStatusItem Preferred Position SlimBar") >= position {
            misplaced = true
            showSettings()
            return
        }
        misplaced = false
        expanded = value
        hiddenZone.setExpanded(value, boundary: divider)
        let action = value ? "收起" : "展开"
        control.button?.setAccessibilityLabel("SlimBar，\(action)图标")
        control.button?.toolTip = value ? "收起图标 · 按住 ⌘ 将图标拖入胶囊即可隐藏" : "展开图标 · 右键打开 SlimBar 设置"
        scheduleCollapse()
    }

    private func scheduleCollapse() {
        collapse?.cancel()
        guard autoHide, expanded, !editing else { return }
        collapse = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                let mouse = NSEvent.mouseLocation
                let inBar = NSScreen.screens.contains { screen in
                    screen.frame.contains(mouse) && mouse.y >= screen.frame.maxY - max(30, screen.safeAreaInsets.top)
                }
                if !inBar && NSEvent.pressedMouseButtons == 0 && !NSEvent.modifierFlags.contains(.command) {
                    self?.setExpanded(false)
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    private func showSettings() {
        if settings == nil {
            let host = NSHostingController(rootView: Preferences(app: self))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable]
            window.setContentSize(host.view.fittingSize)
            window.title = "菜单栏设置"
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(
                self, selector: #selector(settingsClosed), name: NSWindow.willCloseNotification, object: window)
            settings = window
        }
        refresh(.read())
        editing = true
        collapse?.cancel()
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func settingsClosed() {
        editing = false
        scheduleCollapse()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        collapse?.cancel()
        _ = visibilityQueue.sync { NativeVisibility().apply(nil) }
    }
}

private struct Preferences: View {
    @ObservedObject var app: SlimBar

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text("SlimBar").font(.title2.bold())
                    Text("左键切换图标，右键打开设置").foregroundStyle(.secondary)
                }
                Spacer()
                Button(app.expanded ? "收起图标" : "展开图标") { app.setExpanded(!app.expanded) }
                    .buttonStyle(.borderedProminent)
            }

            VStack(spacing: 12) {
                controlRow(.battery, icon: "battery.75", on: "已接入电源", off: "正在用电池")
                Divider()
                controlRow(.wifi, icon: "wifi", on: "已连接", off: "未连接")
                Text("使用动态规则时，点菜单栏的三点可查看已收起的图标。")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary, lineWidth: 1))

            if !app.applied {
                Label("无法应用原生图标规则，请检查 macOS 版本和菜单栏设置。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
            }
            if app.misplaced {
                Label("按住 ⌘ 把三点图标拖近时钟，再收起图标。", systemImage: "arrow.right")
                    .foregroundStyle(.orange)
            }
            Toggle(isOn: $app.autoHide) {
                HStack {
                    Text("展开 8 秒后自动收起")
                    Spacer()
                }
            }
            .toggleStyle(.switch).controlSize(.small)
            VStack(alignment: .leading, spacing: 6) {
                Label("排列图标", systemImage: "command").font(.headline)
                Text("展开后按住 ⌘，把图标拖进胶囊即可隐藏，拖到胶囊右侧即可常驻。打开设置或将指针停在菜单栏时，暂停自动收起。")
                    .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("退出时恢复电池和 Wi-Fi 的显示设置").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("退出 SlimBar") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding([.horizontal, .bottom], 22)
        .padding(.top, 10)
        .frame(width: 430)
        .background(Color(nsColor: .windowBackgroundColor))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func controlRow(_ item: Control, icon: String, on: String, off: String) -> some View {
        let connected = item.condition(in: app.state)
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).frame(width: 26).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium)
                Text(connected.map { $0 ? on : off } ?? "未检测到设备").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Picker(item.title, selection: Binding(get: { item.rule }, set: { app.setRule($0, for: item) })) {
                ForEach(Rule.allCases, id: \.self) { rule in Text(item.label(for: rule)).tag(rule) }
            }
            .labelsHidden().frame(width: 166, alignment: .trailing).disabled(connected == nil)
        }
    }
}
