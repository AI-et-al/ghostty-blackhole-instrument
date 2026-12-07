import AppKit
import Carbon.HIToolbox

/// One line of the menu's "Tracking" list: a session that has a hole.
struct TrackedLine {
    var id: String
    var name: String
    var detail: String            // "43% of context · top right"
    var shown: Bool               // its hole is the one on screen (only marked when one hole is shown at a time)
    var canOpen: Bool             // there is a transcript, so Tokenograph has something to show
}

/// The on/off switch, as a menu bar icon: filled while the hole is allowed to show,
/// dashed while it is switched off. The menu also says which session each hole is
/// tracking, which the hole itself cannot.
final class StatusMenu: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?
    private let menu = NSMenu()
    /// Read each time the menu opens.
    var isOn: () -> Bool = { true }
    var tracked: () -> [TrackedLine] = { [] }
    var shortcutShown = false
    var onlyInView: () -> Bool = { true }
    var onToggle: (() -> Void)?
    var onToggleInView: (() -> Void)?
    var onOpen: ((String) -> Void)?

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Put the icon in the menu bar, or take it out (`"menu_bar": false`).
    func setPresent(_ present: Bool) {
        if present, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.menu = menu
            item = i
            refresh()
        } else if !present, let i = item {
            NSStatusBar.system.removeStatusItem(i)
            item = nil
        }
    }

    func refresh() {
        guard let button = item?.button else { return }
        let on = isOn()
        let image = NSImage(systemSymbolName: on ? "circle.circle.fill" : "circle.dashed",
                            accessibilityDescription: on ? "Black hole on" : "Black hole off")
        image?.isTemplate = true
        button.image = image
        button.toolTip = on ? "Black hole overlay: on" : "Black hole overlay: off"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let on = isOn()
        let toggle = NSMenuItem(title: "Show Black Hole", action: #selector(toggle(_:)), keyEquivalent: shortcutShown ? "b" : "")
        if shortcutShown { toggle.keyEquivalentModifierMask = [.control, .option, .command] }
        toggle.target = self
        toggle.state = on ? .on : .off
        menu.addItem(toggle)
        let one = NSMenuItem(title: "Only for the Session in View", action: #selector(toggleInView(_:)), keyEquivalent: "")
        one.target = self
        one.state = onlyInView() ? .on : .off
        one.isEnabled = on
        one.toolTip = "Off: a hole for every running Code session"
        menu.addItem(one)
        menu.addItem(.separator())
        if !on {
            menu.addItem(note("Off: not watching sessions or the screen"))
        } else {
            let lines = tracked()
            menu.addItem(.sectionHeader(title: lines.count > 1 ? "Tracking \(lines.count) sessions" : "Tracking"))
            if onlyInView(), !lines.isEmpty, !lines.contains(where: { $0.shown }) {
                menu.addItem(note("The session in view is not one of these"))
            }
            if lines.isEmpty { menu.addItem(note("No Code session is running")) }
            for line in lines {
                let entry = NSMenuItem(title: line.name, action: line.canOpen ? #selector(open(_:)) : nil, keyEquivalent: "")
                entry.target = self
                entry.representedObject = line.id
                entry.isEnabled = line.canOpen
                entry.state = line.shown ? .on : .off
                if #available(macOS 14.4, *) { entry.subtitle = line.detail }
                else { entry.title = line.name + "  ·  " + line.detail }
                entry.toolTip = line.canOpen ? "Open this session in Tokenograph" : nil
                menu.addItem(entry)
            }
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Overlay", action: #selector(quit(_:)), keyEquivalent: "")
        quit.target = self
        quit.toolTip = "Stops the helper until the next login, or scripts/switch.py restart-overlay"
        menu.addItem(quit)
    }

    /// --menu-test: where the icon is and what the menu holds right now, as text.
    func describe() -> String {
        guard let item else { return "no menu bar icon" }
        menuNeedsUpdate(menu)
        let frame = item.button?.window?.frame ?? .zero
        var lines = ["menu bar icon \(item.button?.image?.accessibilityDescription ?? "?") at x \(Int(frame.minX)), \(Int(frame.width)) pt wide"]
        for i in menu.items {
            if i.isSeparatorItem { lines.append("  ----"); continue }
            var line = "  " + (i.state == .on ? "✓ " : "") + i.title
            if #available(macOS 14.4, *), let s = i.subtitle { line += "  [\(s)]" }
            if !i.keyEquivalent.isEmpty { line += "  " + HotKey.label }
            if !i.isEnabled { line += "  (not clickable)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private func note(_ text: String) -> NSMenuItem {
        let n = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        n.isEnabled = false
        return n
    }

    @objc private func toggle(_ sender: Any?) { onToggle?() }
    @objc private func toggleInView(_ sender: Any?) { onToggleInView?() }
    @objc private func open(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { onOpen?(id) } }
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }
}

/// A system-wide keyboard shortcut for the switch: Control-Option-Command-B. Carbon's
/// hot keys are the one way to get this without asking for Accessibility permission.
final class HotKey {
    static let label = "⌃⌥⌘B"
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?
    var isRegistered: Bool { ref != nil }

    /// Returns false if the system would not hand the key over (something else has it).
    @discardableResult
    func register() -> Bool {
        if ref != nil { return true }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let me = Unmanaged.passUnretained(self).toOpaque()
            InstallEventHandler(GetApplicationEventTarget(), { _, _, user in
                guard let user else { return noErr }
                let key = Unmanaged<HotKey>.fromOpaque(user).takeUnretainedValue()
                DispatchQueue.main.async { key.onPress?() }
                return noErr
            }, 1, &spec, me, &handler)
        }
        let id = EventHotKeyID(signature: 0x42484F4C /* 'BHOL' */, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey | cmdKey), id,
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { ref = nil }
        return ref != nil
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r) }
        ref = nil
    }
}
