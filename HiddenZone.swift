import AppKit

/// The native status item remains the drop boundary. Each screen gets a
/// click-through background because its mirrored menu bar can have a different layout.
@MainActor
final class HiddenZone {
    private static let collapsedLength: CGFloat = 5000
    private var panels: [NSScreen: CapsulePanel] = [:]
    private var tracking: Task<Void, Never>?
    private var dropSlot: NSStatusItem?

    func setExpanded(_ expanded: Bool, boundary: NSStatusItem) {
        tracking?.cancel()
        if !expanded {
            tracking = nil
            panels.values.forEach { $0.orderOut(nil) }
            panels.removeAll()
            setDropSlot(false)
            boundary.length = Self.collapsedLength
            return
        }

        // Window IDs survive resizing, including mirrored copies on other displays.
        let before = Self.items(onScreen: false)
        let markers = Set(before.filter { $0.rect.width >= Self.collapsedLength }.map(\.id))
        var pinned = Set(before.filter(\.visible).map(\.id))
        boundary.length = 0
        tracking = Task { [weak self] in
            let opening = ContinuousClock.now + .milliseconds(300)
            while !Task.isCancelled, let self {
                let dragging = NSEvent.modifierFlags.contains(.command) && NSEvent.pressedMouseButtons != 0
                update(boundary, markers: markers, pinned: &pinned, dragging: dragging)
                try? await Task.sleep(for: .milliseconds(dragging || .now < opening ? 40 : 300))
            }
        }
    }

    // An unsaved item is inserted at the start of the movable items, between
    // system overlays and the boundary. Dropping on either side keeps the
    // incoming item in the folded section. Never remove the slot mid-drag.
    private func setDropSlot(_ needed: Bool) {
        if needed, dropSlot == nil {
            let slot = NSStatusBar.system.statusItem(withLength: 48)
            slot.button?.isTransparent = true
            slot.button?.isEnabled = false
            slot.button?.setAccessibilityElement(false)
            dropSlot = slot
        } else if !needed, let slot = dropSlot {
            NSStatusBar.system.removeStatusItem(slot)
            dropSlot = nil
        }
    }

    private struct Item {
        let id: CGWindowID
        let owner: pid_t
        let visible: Bool
        let rect: CGRect
    }

    // Read only the geometry and identity of status items, never window titles or pixels.
    private static func items(onScreen: Bool) -> [Item] {
        let options: CGWindowListOption = onScreen ? [.optionOnScreenOnly, .excludeDesktopElements] : .excludeDesktopElements
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty else { return nil }
            let visible = window[kCGWindowIsOnscreen as String] as? Bool == true
            return Item(id: id, owner: owner, visible: visible, rect: rect)
        }
    }

    private func update(_ boundary: NSStatusItem, markers: Set<CGWindowID>,
                        pinned: inout Set<CGWindowID>, dragging: Bool) {
        guard let button = boundary.button, let width = button.window?.frame.width else { return }
        let items = Self.items(onScreen: true)
        let lightIcons = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let screens = NSScreen.screens
        let originY = screens.first?.frame.maxY ?? 0
        var shown = Set<NSScreen>()
        var needsSlot = false
        for screen in screens {
            // WindowServer uses top-left coordinates. AppKit uses bottom-left.
            let top = originY - screen.frame.maxY
            let row = items.filter { item in
                abs(item.rect.minY - top) < 1 && screen.frame.minX <= item.rect.midX && item.rect.midX < screen.frame.maxX
            }
            // A display added after expansion has no cached marker ID.
            guard let marker = row.first(where: { markers.contains($0.id) }) ??
                    row.first(where: { $0.rect.width == width && width < 24 }),
                  marker.rect.width < 24, marker.rect.height >= 16 else { continue }
            // Live Activities stay visible when folded but jump to the far left
            // when expanded. Don't tint them. Ordinary pinned items can be dragged in.
            pinned.subtract(row.filter { $0.rect.minX >= marker.rect.maxX - 0.5 }.map(\.id))
            let limit = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
            var hidden = row.filter {
                $0.owner == marker.owner && !pinned.contains($0.id) &&
                    $0.rect.minX >= limit && $0.rect.maxX <= marker.rect.minX + 0.5
            }
            let slotWidth = dropSlot?.button?.window?.frame.width
            if let slot = hidden.firstIndex(where: { $0.rect.width == slotWidth }) {
                hidden.remove(at: slot)
            }
            let left = hidden.map(\.rect.minX).min()
            needsSlot = needsSlot || left == nil
            let right = marker.rect.minX
            let start = max(limit, left ?? (right - (slotWidth ?? 64)))
            guard right - start >= 16 else { continue }
            let height = min(24, marker.rect.height - 4, right - start)
            let frame = NSRect(x: start, y: screen.frame.maxY - (marker.rect.height + height) / 2,
                               width: right - start, height: height)
            let panel = panels[screen] ?? CapsulePanel()
            panels[screen] = panel
            shown.insert(screen)
            panel.show(frame: frame, empty: left == nil, lightIcons: lightIcons)
        }
        if !dragging, !shown.isEmpty { setDropSlot(needsSlot) }
        for key in panels.keys where !shown.contains(key) {
            panels.removeValue(forKey: key)?.orderOut(nil)
        }
    }
}

private final class CapsulePanel: NSPanel {
    private let hint = NSTextField(labelWithString: "⌘ 拖入")
    private var usesLightIcons: Bool?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .mainMenu
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        contentView?.wantsLayer = true
        hint.font = .systemFont(ofSize: 11, weight: .medium)
        hint.alignment = .center
        contentView?.addSubview(hint)
    }

    func show(frame: NSRect, empty: Bool, lightIcons: Bool) {
        guard !isVisible || self.frame != frame || hint.isHidden == empty || usesLightIcons != lightIcons else { return }
        usesLightIcons = lightIcons
        if self.frame != frame { setFrame(frame, display: true) }
        let ink: NSColor = lightIcons ? .white : .black
        if let layer = contentView?.layer {
            layer.cornerRadius = frame.height / 2
            layer.backgroundColor = NSColor(white: lightIcons ? 0.27 : 0.78, alpha: empty ? 0.65 : 0.52).cgColor
            layer.borderColor = ink.withAlphaComponent(0.22).cgColor
            layer.borderWidth = 0.5
        }
        hint.isHidden = !empty
        if empty {
            hint.stringValue = frame.width >= 48 ? "⌘ 拖入" : "⌘"
            hint.sizeToFit()
            hint.textColor = ink.withAlphaComponent(0.9)
            hint.setFrameOrigin(NSPoint(x: (frame.width - hint.frame.width) / 2, y: (frame.height - hint.frame.height) / 2))
        }
        if !isVisible { orderFrontRegardless() }
    }
}
