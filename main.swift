import AppKit
import ApplicationServices

// Popup: window list with pinning and system requests. Never stores or logs window titles.

// German on German systems, English everywhere else.
let german = Locale.preferredLanguages.first?.hasPrefix("de") ?? false
func L(_ de: String, _ en: String) -> String { german ? de : en }

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

let systemPromptOwners: Set<String> = [
    "UserNotificationCenter", "SecurityAgent", "CoreServicesUIAgent", "universalAccessAuthWarn",
    "coreautha", "coreauthd", "LocalAuthenticationRemoteService",
]

struct Win {
    let element: AXUIElement?
    let pid: pid_t
    let id: CGWindowID
    let app: String
    let title: String
    let icon: NSImage?
}

struct CGWin {
    let id: CGWindowID
    let pid: pid_t
    let owner: String
    let layer: Int
    let frame: CGRect
}

func onScreenWindows() -> [CGWin] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { d in
        guard let id = d[kCGWindowNumber as String] as? CGWindowID,
              let pid = d[kCGWindowOwnerPID as String] as? pid_t,
              let b = d[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: b) else { return nil }
        if (d[kCGWindowAlpha as String] as? Double ?? 1) == 0 { return nil }
        return CGWin(id: id, pid: pid, owner: d[kCGWindowOwnerName as String] as? String ?? "",
                     layer: d[kCGWindowLayer as String] as? Int ?? 0, frame: frame)
    }
}

func axValue(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
}

func axApp(_ pid: pid_t) -> AXUIElement {
    let a = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(a, 0.25) // hung apps must not block Popup
    return a
}

func axWindows(_ pid: pid_t) -> [AXUIElement] {
    axValue(axApp(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
}

func windowID(_ e: AXUIElement) -> CGWindowID {
    var id: CGWindowID = 0
    _ = _AXUIElementGetWindow(e, &id)
    return id
}

func listWindows() -> [Win] {
    var out: [Win] = []
    let own = getpid()
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != own {
        for w in axWindows(app.processIdentifier) {
            let sub = axValue(w, kAXSubroleAttribute) as? String
            guard sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole else { continue }
            let title = axValue(w, kAXTitleAttribute) as? String ?? ""
            let name = app.localizedName ?? "?"
            out.append(Win(element: w, pid: app.processIdentifier, id: windowID(w), app: name,
                           title: title.isEmpty ? name : title, icon: app.icon))
        }
    }
    return out
}

func dialogText(_ e: AXUIElement, depth: Int = 0) -> [String] {
    if depth > 4 { return [] }
    if axValue(e, kAXRoleAttribute) as? String == kAXStaticTextRole, let s = axValue(e, kAXValueAttribute) as? String {
        return [s]
    }
    return (axValue(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { dialogText($0, depth: depth + 1) }
}

func systemPrompts() -> [Win] {
    onScreenWindows().filter { systemPromptOwners.contains($0.owner) && $0.frame.width > 150 && $0.frame.height > 60 }.map { c in
        let el = axWindows(c.pid).first { windowID($0) == c.id }
        let text = el.map { dialogText($0).joined(separator: " ") } ?? ""
        return Win(element: el, pid: c.pid, id: c.id, app: c.owner,
                   title: text.isEmpty ? L("Das System fragt etwas – hier klicken", "The system is asking something – click here") : text,
                   icon: NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: nil))
    }
}

/// Brings a window and its app to the front.
func bringToFront(_ w: Win) {
    if let e = w.element {
        AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(e, kAXRaiseAction as CFString)
    }
    AXUIElementSetAttributeValue(axApp(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    NSRunningApplication(processIdentifier: w.pid)?.activate()
}

func isMinimized(_ w: Win) -> Bool {
    w.element.map { axValue($0, kAXMinimizedAttribute) as? Bool ?? false } ?? false
}

func setMinimized(_ w: Win, _ on: Bool) {
    if let e = w.element { AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, on ? kCFBooleanTrue : kCFBooleanFalse) }
}

/// Presses the red close button. The app itself asks about unsaved changes.
func closeWindow(_ w: Win) {
    if let e = w.element, let b = axValue(e, kAXCloseButtonAttribute) {
        AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString)
    }
}

/// Normal windows from front to back, excluding Popup.
func stacked() -> [CGWin] {
    onScreenWindows().filter { $0.layer == 0 && $0.pid != getpid() && $0.frame.width > 100 && $0.frame.height > 80 }
}

/// Is an unpinned window covering a pinned one?
func isCovered(_ pinned: [Win]) -> Bool {
    let ids = Set(pinned.map(\.id))
    var above: [CGRect] = []
    for c in onScreenWindows() where c.layer == 0 && c.pid != getpid() {
        if ids.contains(c.id) {
            if above.contains(where: { $0.intersects(c.frame) }) { return true }
        } else if c.frame.width > 100 && c.frame.height > 80 {
            above.append(c.frame)
        }
    }
    return false
}

func focusedWindowID() -> CGWindowID? {
    guard let app = NSWorkspace.shared.frontmostApplication,
          let w = axValue(axApp(app.processIdentifier), kAXFocusedWindowAttribute) else { return nil }
    return windowID(w as! AXUIElement)
}

enum Row {
    case header(String)
    case hint(String)
    case system(Win)
    case pinned(Win, Int)
    case normal(Win)
    case close(Int)
}

let rowType = NSPasteboard.PasteboardType("local.popup.row")
let panelWidth: CGFloat = 270
let barHeight: CGFloat = 30

final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

final class FirstMouseTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class Popup: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var panel: NSPanel!
    let table = FirstMouseTable()
    let scroll = NSScrollView()
    let label = NSTextField(labelWithString: "Popup")
    var pauseButton: NSButton!
    var rows: [Row] = []
    var windows: [Win] = []
    var pinned: [Win] = []
    var prompts: [Win] = []
    var knownPrompts: Set<CGWindowID> = []
    var expanded = false
    var hovering = false
    var dragging = false
    var paused = false
    var enforceWork: DispatchWorkItem?
    var lastEnforce = Date.distantPast
    var demo = false
    var aboveBefore: [CGWindowID: [CGWindowID]] = [:] // what was above it before raising
    var lowered: Set<CGWindowID> = []                 // pinned, but currently sent back
    var selected: Set<CGWindowID> = []
    var hiddenByUs: [Win] = []
    var onlyButton: NSButton!
    var shown = ""
    var draggedID: CGWindowID?
    var chosen: CGWindowID? // chosen in Popup: stays in front until you go elsewhere

    func applicationDidFinishLaunching(_ n: Notification) {
        buildPanel()
        if demo { return }
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(somethingChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.somethingChanged() }
        refresh()
    }

    func buildPanel() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel = NSPanel(contentRect: NSRect(x: screen.maxX - panelWidth - 8, y: screen.maxY - barHeight, width: panelWidth, height: barHeight),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let root = HoverView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: barHeight))
        root.onHover = { [weak self] inside in self?.hover(inside) }
        root.wantsLayer = true
        root.layer?.cornerRadius = 9
        root.layer?.masksToBounds = true

        let bg = NSVisualEffectView(frame: root.bounds)
        bg.material = .menu
        bg.state = .active
        bg.autoresizingMask = [.width, .height]
        root.addSubview(bg)

        label.font = .boldSystemFont(ofSize: 13)
        label.frame = NSRect(x: 10, y: barHeight - 23, width: 170, height: 17)
        label.autoresizingMask = [.minYMargin]
        root.addSubview(label)

        func button(_ symbol: String, _ tip: String, _ x: CGFloat, _ action: Selector) -> NSButton {
            let b = FirstMouseButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
            b.isBordered = false
            b.toolTip = tip
            b.frame = NSRect(x: x, y: barHeight - 26, width: 24, height: 22)
            b.autoresizingMask = [.minYMargin]
            root.addSubview(b)
            return b
        }
        pauseButton = button("pause.circle", L("Obenhalten pausieren", "Pause keeping on top"), panelWidth - 58, #selector(togglePause))
        onlyButton = button("arrow.down.right.and.arrow.up.left", L("Nur Angeheftete zeigen", "Show pinned windows only"), panelWidth - 86, #selector(onlyPinned))
        _ = button("xmark.circle", L("Popup beenden", "Quit Popup"), panelWidth - 30, #selector(quit))

        let col = NSTableColumn(identifier: .init("c"))
        col.width = panelWidth - 4
        table.addTableColumn(col)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.registerForDraggedTypes([rowType])
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 0)
        scroll.autoresizingMask = [.width, .height]
        scroll.isHidden = true
        root.addSubview(scroll)

        panel.contentView = root
        panel.orderFrontRegardless()
    }

    @objc func quit() { NSApp.terminate(nil) }

    @objc func togglePause() {
        paused.toggle()
        pauseButton.image = NSImage(systemSymbolName: paused ? "play.circle.fill" : "pause.circle", accessibilityDescription: nil)
        pauseButton.toolTip = paused ? L("Obenhalten fortsetzen", "Resume keeping on top") : L("Obenhalten pausieren", "Pause keeping on top")
        if !paused { somethingChanged() }
    }

    @objc func onlyPinned() {
        if hiddenByUs.isEmpty {
            if pinned.isEmpty { NSSound.beep(); return } // otherwise everything would disappear
            refresh()
            let ids = Set(pinned.map(\.id))
            hiddenByUs = windows.filter { !ids.contains($0.id) && !isMinimized($0) }
            hiddenByUs.forEach { setMinimized($0, true) }
            lowered = []
            for w in pinned.reversed() { bringToFront(w) }
        } else {
            hiddenByUs.forEach { setMinimized($0, false) }
            hiddenByUs = []
        }
        updateOnlyButton()
    }

    func updateOnlyButton() {
        let on = !hiddenByUs.isEmpty
        onlyButton.image = NSImage(systemSymbolName: on ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", accessibilityDescription: nil)
        onlyButton.toolTip = on ? L("Die anderen wieder zeigen", "Show the others again") : L("Nur Angeheftete zeigen", "Show pinned windows only")
    }

    /// First click raises, second click puts the window back where it was.
    func toggleFront(_ w: Win) {
        lastEnforce = Date()
        let order = stacked()
        if order.first?.id == w.id, !isMinimized(w) {
            if pinned.contains(where: { $0.id == w.id }) { lowered.insert(w.id) }
            var above = (aboveBefore.removeValue(forKey: w.id) ?? []).compactMap { id in windows.first { $0.id == id } }
            if above.isEmpty { // was already in front: raise the next window over it
                above = order.dropFirst().compactMap { c in windows.first { $0.id == c.id } }.prefix(1).map { $0 }
            }
            chosen = nil
            raiseInOrder(Array(above.reversed()))
        } else {
            lowered.remove(w.id)
            chosen = w.id
            if let i = order.firstIndex(where: { $0.id == w.id }) {
                let frame = order[i].frame
                aboveBefore[w.id] = order.prefix(i).filter { $0.frame.intersects(frame) }.prefix(6).map(\.id)
            } else {
                aboveBefore[w.id] = order.first.map { [$0.id] } ?? []
            }
            bringToFront(w)
        }
    }

    @objc func toggleSelect(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag) else { return }
        switch rows[sender.tag] {
        case .pinned(let w, _), .normal(let w): selected.formSymmetricDifference([w.id])
        default: return
        }
        rebuild(trusted: true)
    }

    func closeSelected() {
        windows.filter { selected.contains($0.id) }.forEach(closeWindow)
        selected = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }

    // MARK: Expand and collapse

    func hover(_ inside: Bool) {
        hovering = inside
        if inside {
            refresh()
            setExpanded(true)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, !self.hovering, !self.dragging, self.prompts.isEmpty else { return }
                self.setExpanded(false)
            }
        }
    }

    func setExpanded(_ on: Bool) {
        expanded = on
        var height = barHeight
        if on {
            let content = rows.indices.reduce(CGFloat(0)) { $0 + tableView(table, heightOfRow: $1) + table.intercellSpacing.height }
            let screen = (panel.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
            height = barHeight + min(content + 6, screen - barHeight - 20)
        }
        var f = panel.frame
        f.origin.y = f.maxY - height
        f.size.height = height
        scroll.isHidden = !on
        panel.setFrame(f, display: true)
        scroll.frame = NSRect(x: 0, y: 0, width: panelWidth, height: max(0, height - barHeight))
    }

    // MARK: Data

    func refresh() {
        if dragging || NSEvent.pressedMouseButtons != 0 { return } // do not rebuild under the mouse pointer
        let trusted = AXIsProcessTrusted()
        windows = trusted ? listWindows() : []
        // Refresh titles of pinned windows. Closed ones are dropped,
        // windows on another Space or of a hidden app are kept.
        pinned = pinned.compactMap { p in
            if let w = windows.first(where: { $0.id == p.id }) { return w }
            guard let e = p.element, axValue(e, kAXRoleAttribute) != nil else { return nil }
            return p
        }
        prompts = systemPrompts()
        selected.formIntersection(windows.map(\.id))
        rebuild(trusted: trusted)
        let ids = Set(prompts.map(\.id))
        let fresh = prompts.filter { !knownPrompts.contains($0.id) }
        let closed = !knownPrompts.isEmpty && ids.isEmpty
        knownPrompts = ids
        if let p = fresh.first { announce(p) }
        if closed && !hovering { setExpanded(false) }
    }

    func rebuild(trusted: Bool) {
        var r: [Row] = []
        if !prompts.isEmpty {
            r.append(.header(L("Systemanfrage", "System request")))
            r += prompts.map { .system($0) }
        }
        if !selected.isEmpty { r.append(.close(selected.count)) }
        if !trusted {
            r.append(.hint(L("Bedienungshilfen für Popup erlauben (hier klicken)", "Allow Accessibility for Popup (click here)")))
        } else {
            r.append(.header(L("Oben halten (Rang)", "Keep on top (rank)")))
            if pinned.isEmpty { r.append(.hint(L("Fenster hierher ziehen", "Drag windows here"))) }
            r += pinned.enumerated().map { .pinned($0.element, $0.offset + 1) }
            r.append(.header(L("Fenster", "Windows")))
            let ids = Set(pinned.map(\.id))
            r += windows.filter { !ids.contains($0.id) }.map { .normal($0) }
        }
        rows = r
        let state = r.map { row -> String in
            switch row {
            case .header(let s), .hint(let s): return s
            case .close(let n): return "close\(n)"
            case .system(let w): return "s\(w.id)\(w.title)"
            case .pinned(let w, let n): return "p\(n) \(w.id) \(selected.contains(w.id)) \(w.title)"
            case .normal(let w): return "n\(w.id) \(selected.contains(w.id)) \(w.title)"
            }
        }.joined(separator: "\n")
        if state != shown { shown = state; table.reloadData() }
        label.stringValue = !prompts.isEmpty ? L("Popup – Systemanfrage!", "Popup – system request!") : pinned.isEmpty ? "Popup" : "Popup · \(pinned.count) \(L("oben", "on top"))"
        label.textColor = prompts.isEmpty ? .labelColor : .systemRed
        if expanded { setExpanded(true) }
    }

    /// New system request: expand, move the dialog next to Popup and raise it. Only the user clicks it.
    func announce(_ p: Win) {
        setExpanded(true)
        panel.orderFrontRegardless()
        NSSound(named: "Ping")?.play()
        if let e = p.element, let screen = panel.screen, let top = NSScreen.screens.first?.frame.maxY {
            let width = onScreenWindows().first { $0.id == p.id }?.frame.width ?? 420
            var x = panel.frame.minX - width - 12
            if x < screen.frame.minX { x = panel.frame.maxX + 12 }
            var point = CGPoint(x: x, y: top - panel.frame.maxY) // AX counts from the top
            if let v = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
        }
        bringToFront(p)
    }

    // MARK: Keep on top

    @objc func somethingChanged() {
        enforceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.enforce() }
        enforceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func enforce() {
        let keep = pinned.filter { !lowered.contains($0.id) && !isMinimized($0) }
        guard !paused, !dragging, !keep.isEmpty, prompts.isEmpty, systemPrompts().isEmpty,
              NSEvent.pressedMouseButtons == 0, Date().timeIntervalSince(lastEnforce) > 0.8 else { return }
        // Do not disturb someone working in a pinned or just chosen window.
        if let f = focusedWindowID() {
            if f == chosen || pinned.contains(where: { $0.id == f }) { return }
            chosen = nil
        }
        guard isCovered(keep) else { return }
        lastEnforce = Date()
        // Try without moving focus first …
        for w in keep.reversed() { if let e = w.element { AXUIElementPerformAction(e, kAXRaiseAction as CFString) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, isCovered(keep) else { return }
            // … otherwise activate the apps one by one, rank 1 last.
            self.raiseInOrder(Array(keep.reversed()))
            self.lastEnforce = Date()
        }
    }

    func raiseInOrder(_ list: [Win]) {
        guard let first = list.first else { return }
        bringToFront(first)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.raiseInOrder(Array(list.dropFirst())) }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return 20
        case .system: return 62
        default: return 24
        }
    }

    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let w = panelWidth - 4, h = tableView(t, heightOfRow: row)
        let cell = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        func text(_ s: String, _ x: CGFloat, _ width: CGFloat, _ font: NSFont, _ color: NSColor = .labelColor, lines: Int = 1) {
            let l = lines > 1 ? NSTextField(wrappingLabelWithString: s) : NSTextField(labelWithString: s)
            l.font = font
            l.textColor = color
            l.maximumNumberOfLines = lines
            l.isSelectable = false
            if lines == 1 { l.lineBreakMode = .byTruncatingTail }
            l.cell?.truncatesLastVisibleLine = true
            l.frame = lines > 1 ? NSRect(x: x, y: 3, width: width, height: h - 6) : NSRect(x: x, y: (h - 17) / 2, width: width, height: 17)
            cell.addSubview(l)
        }
        func icon(_ image: NSImage?, _ x: CGFloat) {
            guard let image else { return }
            let v = NSImageView(frame: NSRect(x: x, y: (h - 16) / 2, width: 16, height: 16))
            v.image = image
            cell.addSubview(v)
        }
        func pinButton(_ on: Bool) {
            let b = FirstMouseButton(image: NSImage(systemSymbolName: on ? "pin.fill" : "pin", accessibilityDescription: L("Anheften", "Pin"))!,
                                     target: self, action: #selector(togglePin(_:)))
            b.isBordered = false
            b.tag = row
            b.toolTip = on ? L("Lösen", "Unpin") : L("Oben halten", "Keep on top")
            b.frame = NSRect(x: w - 28, y: 1, width: 22, height: h - 2)
            cell.addSubview(b)
        }
        func checkBox(_ win: Win) {
            let b = FirstMouseButton(checkboxWithTitle: "", target: self, action: #selector(toggleSelect(_:)))
            b.tag = row
            b.state = selected.contains(win.id) ? .on : .off
            b.toolTip = L("Zum Schließen auswählen", "Select to close")
            b.frame = NSRect(x: 6, y: (h - 18) / 2, width: 18, height: 18)
            cell.addSubview(b)
        }
        let normal = NSFont.systemFont(ofSize: 12)
        switch rows[row] {
        case .header(let s): text(s.uppercased(), 8, w - 16, .boldSystemFont(ofSize: 10), .secondaryLabelColor)
        case .hint(let s): text(s, 10, w - 20, .systemFont(ofSize: 11), .secondaryLabelColor)
        case .system(let win):
            icon(win.icon, 8)
            text(win.title, 30, w - 38, normal, .systemRed, lines: 3)
            cell.toolTip = win.title
        case .pinned(let win, let rank):
            checkBox(win)
            text("\(rank).", 26, 18, .monospacedDigitSystemFont(ofSize: 12, weight: .bold))
            icon(win.icon, 46)
            text(win.title, 66, w - 98, normal)
            cell.toolTip = "\(win.app): \(win.title)"
            pinButton(true)
        case .normal(let win):
            checkBox(win)
            icon(win.icon, 28)
            text(win.title, 48, w - 80, normal, isMinimized(win) ? .tertiaryLabelColor : .labelColor)
            cell.toolTip = "\(win.app): \(win.title)"
            pinButton(false)
        case .close(let n):
            text(L("✕  \(n) ausgewählte Fenster schließen", "✕  Close \(n) selected windows"), 10, w - 20, .boldSystemFont(ofSize: 12), .systemRed)
        }
        return cell
    }

    @objc func clicked() {
        let row = table.clickedRow
        if (NSApp.currentEvent?.clickCount ?? 1) > 1 { return } // a double click must not send it straight back
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .system(let w):
            lastEnforce = Date()
            bringToFront(w)
        case .pinned(let w, _), .normal(let w):
            toggleFront(w)
        case .close:
            closeSelected()
        case .hint:
            if !AXIsProcessTrusted() {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        case .header: break
        }
    }

    @objc func togglePin(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag) else { return }
        switch rows[sender.tag] {
        case .pinned(let w, _): pinned.removeAll { $0.id == w.id }
        case .normal(let w): pinned.append(w)
        default: return
        }
        rebuild(trusted: true)
        somethingChanged()
    }

    // MARK: Dragging

    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        switch rows[row] {
        case .pinned(let w, _), .normal(let w):
            let item = NSPasteboardItem()
            item.setString(String(w.id), forType: rowType)
            return item
        default: return nil
        }
    }

    func tableView(_ t: NSTableView, draggingSession: NSDraggingSession, willBeginAt: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        dragging = true
        draggedID = nil
        if let i = rowIndexes.first, rows.indices.contains(i) {
            switch rows[i] {
            case .pinned(let w, _), .normal(let w): draggedID = w.id
            default: break
            }
        }
        // Selected rows do not snap back: releasing outside closes them.
        draggingSession.animatesToStartingPositionsOnCancelOrFail = !(draggedID.map(selected.contains) ?? false)
    }

    func tableView(_ t: NSTableView, draggingSession: NSDraggingSession, endedAt: NSPoint, operation: NSDragOperation) {
        dragging = false
        // Dragged out of Popup and released (not cancelled with Esc): close the selection.
        if operation == [], let id = draggedID, selected.contains(id), !panel.frame.contains(endedAt),
           !CGEventSource.keyState(.combinedSessionState, key: 53) {
            closeSelected()
        }
        draggedID = nil
        refresh()
        if !panel.frame.contains(NSEvent.mouseLocation) { hover(false) }
    }

    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        let over = t.row(at: t.convert(info.draggingLocation, from: nil))
        if rows.indices.contains(over), case .close = rows[over] {
            guard let id = draggedID, selected.contains(id) else { return [] }
            t.setDropRow(over, dropOperation: .on)
            return .move
        }
        t.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let s = info.draggingPasteboard.string(forType: rowType), let id = CGWindowID(s),
              let win = (pinned + windows).first(where: { $0.id == id }) else { return false }
        if dropOperation == .on, rows.indices.contains(row), case .close = rows[row] {
            dragging = false
            closeSelected()
            return true
        }
        let fensterHeader = rows.firstIndex { if case .header(let s) = $0 { return s == L("Fenster", "Windows") }; return false } ?? rows.count
        let before = rows.prefix(row).filter { if case .pinned(let w, _) = $0 { return w.id != id }; return false }.count
        pinned.removeAll { $0.id == id }
        if row <= fensterHeader { pinned.insert(win, at: min(before, pinned.count)) }
        dragging = false
        rebuild(trusted: true)
        lastEnforce = .distantPast
        somethingChanged()
        return true
    }
}

// MARK: Test modes (own windows only, no foreign titles)

func runTestWindow(_ x: CGFloat) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let w = NSWindow(contentRect: NSRect(x: x, y: 300, width: 400, height: 300), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    w.title = "Popup-Test"
    w.makeKeyAndOrderFront(nil)
    app.activate()
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(0) }
    app.run()
    exit(0)
}

func runSelfTest(_ path: String) -> Never {
    var lines = ["trusted=\(AXIsProcessTrusted())"]
    if AXIsProcessTrusted() {
        func spawn(_ x: Int) -> Process {
            let p = Process()
            p.executableURL = Bundle.main.executableURL
            p.arguments = ["--testwindow", String(x)]
            try? p.run()
            Thread.sleep(forTimeInterval: 1.5)
            return p
        }
        let a = spawn(300), b = spawn(450)
        func win(_ p: Process) -> Win? {
            axWindows(p.processIdentifier).first.map {
                Win(element: $0, pid: p.processIdentifier, id: windowID($0), app: "Test", title: "Test", icon: nil)
            }
        }
        func aOnTop() -> Bool {
            onScreenWindows().first { $0.pid == a.processIdentifier || $0.pid == b.processIdentifier }?.pid == a.processIdentifier
        }
        if let wa = win(a), let wb = win(b) {
            bringToFront(wb); Thread.sleep(forTimeInterval: 0.6)
            lines.append("covered_detected=\(isCovered([wa]))")
            AXUIElementPerformAction(wa.element!, kAXRaiseAction as CFString); Thread.sleep(forTimeInterval: 0.6)
            lines.append("raise_without_focus=\(aOnTop())")
            bringToFront(wb); Thread.sleep(forTimeInterval: 0.6)
            bringToFront(wa); Thread.sleep(forTimeInterval: 0.6)
            lines.append("bring_to_front=\(aOnTop())")
            bringToFront(wb); Thread.sleep(forTimeInterval: 0.6)
            setMinimized(wa, true); Thread.sleep(forTimeInterval: 1.0)
            lines.append("minimize=\(isMinimized(wa))")
            setMinimized(wa, false); Thread.sleep(forTimeInterval: 1.0)
            lines.append("restore=\(!isMinimized(wa))")
            closeWindow(wa); Thread.sleep(forTimeInterval: 0.6)
            lines.append("close=\(axWindows(a.processIdentifier).isEmpty)")
        } else {
            lines.append("test_windows=missing")
        }
        a.terminate(); b.terminate()
        lines.append("window_count=\(listWindows().count)")
    }
    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    exit(0)
}

/// Renders the UI with made-up windows into a PNG file.
func runRender(_ path: String) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let p = Popup()
    p.demo = true
    p.buildPanel()
    func tile(_ symbol: String, _ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            color.setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold).applying(.init(paletteColors: [.white]))
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                s.draw(in: NSRect(x: (16 - s.size.width) / 2, y: (16 - s.size.height) / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
    }
    func w(_ id: CGWindowID, _ symbol: String, _ color: NSColor, _ title: String) -> Win {
        Win(element: nil, pid: 0, id: id, app: "Demo", title: title, icon: tile(symbol, color))
    }
    p.pinned = [w(1, "folder.fill", .systemBlue, "Downloads"),
                w(2, "doc.text.fill", .systemOrange, L("Einladung Sommerfest", "Summer party invitation"))]
    p.windows = p.pinned + [
        w(3, "envelope.fill", .systemTeal, L("Posteingang", "Inbox")),
        w(4, "globe", .systemIndigo, L("Wetter am Wochenende", "Weekend weather")),
        w(5, "calendar", .systemPurple, L("Kalender – Januar", "Calendar – January")),
        w(6, "photo.fill", .systemGreen, L("Urlaubsfotos", "Holiday photos")),
        w(7, "music.note", .systemPink, L("Meine Musik", "My music")),
    ]
    p.rebuild(trusted: true)
    p.setExpanded(true)
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    let v = p.panel.contentView!
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width) * 2, pixelsHigh: Int(v.bounds.height) * 2,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = v.bounds.size
    v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    exit(0)
}

let args = CommandLine.arguments
if args.count > 2 && args[1] == "--testwindow" { runTestWindow(CGFloat(Double(args[2]) ?? 300)) }
if args.count > 2 && args[1] == "--selftest" { runSelfTest(args[2]) }
if args.count > 2 && args[1] == "--render" { runRender(args[2]) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Popup()
app.delegate = delegate
app.run()
