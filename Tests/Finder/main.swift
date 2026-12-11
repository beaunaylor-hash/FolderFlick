import AppKit
import ApplicationServices

func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func attr(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    AXUIElementCopyAttributeValue(item, key as CFString, &result)
    return result
}

func center(_ item: AXUIElement) -> CGPoint? {
    guard let position = attr(item, kAXPositionAttribute), let size = attr(item, kAXSizeAttribute),
          CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s),
          s.width > 0, s.height > 0 else { return nil }
    return CGPoint(x: p.x + min(24, s.width / 2), y: p.y + s.height / 2)
}

func locate(_ node: AXUIElement, file: URL, depth: Int = 0) -> CGPoint? {
    guard depth < 18 else { return nil }
    for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
        if let value = attr(node, key) as? String, [file.lastPathComponent, file.deletingPathExtension().lastPathComponent].contains(value),
           let p = center(node) { return p }
    }
    for child in attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let p = locate(child, file: file, depth: depth + 1) { return p }
    }
    return nil
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
    let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type,
                    mouseCursorPosition: point, mouseButton: .left)!
    e.setIntegerValueField(.mouseEventClickState, value: 1)
    e.post(tap: .cghidEventTap)
}

func test() throws {
    guard AXIsProcessTrusted() else { throw FilingError("The test process needs Accessibility permission for the live check.") }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FolderFlick-check-" + UUID().uuidString, isDirectory: true)
    let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
    let target = root.appendingPathComponent("Destination", isDirectory: true)
    let file = inbox.appendingPathComponent("FolderFlick-fixture-" + UUID().uuidString + ".txt")
    let suite = root.lastPathComponent
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    for dir in [inbox, target] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    try Data("Finder hold test".utf8).write(to: file)
    NSWorkspace.shared.activateFileViewerSelecting([file])
    spin(1)
    let setView = NSAppleScript(source: """
    tell application "Finder"
        if (target of front Finder window as alias) is (POSIX file "\(inbox.path)" as alias) then
            set current view of front Finder window to list view
        end if
    end tell
    """)
    var viewError: NSDictionary?
    setView?.executeAndReturnError(&viewError)
    guard viewError == nil else { throw FilingError("The live test needs Finder automation to select list view.") }
    spin(0.5)
    guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
          let win = attr(AXUIElementCreateApplication(finder.processIdentifier), kAXFocusedWindowAttribute),
          CFGetTypeID(win) == AXUIElementGetTypeID(),
          let namePoint = locate(win as! AXUIElement, file: file) else {
        throw FilingError("Could not identify the fixture in the focused Finder window.")
    }
    var p = namePoint
    var item: AXUIElement?
    AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &item)
    while let node = item, attr(node, kAXRoleAttribute) as? String != "AXRow" {
        guard let parent = attr(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        item = (parent as! AXUIElement)
    }
    if let row = item, attr(row, kAXRoleAttribute) as? String == "AXRow",
       let cells = attr(row, kAXChildrenAttribute) as? [AXUIElement],
       let metadata = cells.dropFirst().first, let other = center(metadata) { p = other }
    guard let hit = FinderHit.at(p) else { throw FilingError("Finder row hit test failed.") }
    switch hit {
    case .file(let url): guard url.path == file.path || url.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path else { throw FilingError("Wrong file") }
    case .names(let names):
        var found: URL?
        FinderHit.selectedFile(matching: names) { found = $0 }
        for _ in 0..<40 where found == nil { spin(0.1) }
        guard found?.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path else { throw FilingError("The Finder selection could not be matched to the fixture.") }
    }
    let filing = Filing(defaults: defaults)
    let id = try FileIdentity(file)
    var popup: Palette?, hovered: CGPoint?, moved = false
    let gesture = HoldGesture()
    gesture.present = { url, point in
        guard (try? FileIdentity(url)) == id else { return false }
        popup = Palette(file: url, folders: [target, root, inbox, fm.temporaryDirectory], at: point)
        return true
    }
    gesture.hover = { point in popup?.hover(point); hovered = point }
    gesture.release = { point in
        if case .folder(let folder) = popup?.finish(point) {
            do { try filing.move(file, into: folder, expecting: id); moved = true }
            catch { print(error.localizedDescription) }
        }
        popup = nil
    }
    gesture.start()
    guard gesture.isRunning else { throw FilingError("Could not start the mouse event tap.") }
    mouse(.mouseMoved, p)
    mouse(.leftMouseDown, p)
    spin(0.06)
    mouse(.leftMouseUp, p)
    spin(0.52)
    guard popup == nil, !moved else { throw FilingError("Short click opened the palette.") }
    mouse(.leftMouseDown, p)
    spin(0.04)
    let drag = CGPoint(x: p.x + 8, y: p.y)
    mouse(.leftMouseDragged, drag)
    spin(0.55)
    mouse(.leftMouseDragged, p)
    mouse(.leftMouseUp, p)
    spin(0.4)
    guard popup == nil, !moved else { throw FilingError("Immediate drag opened the palette.") }
    mouse(.leftMouseDown, p)
    spin(0.85)
    guard popup != nil else { mouse(.leftMouseUp, p); throw FilingError("Hold did not open a palette for cancellation.") }
    mouse(.leftMouseUp, p)
    spin(0.2)
    guard popup == nil, !moved else { throw FilingError("Release in place should cancel.") }
    mouse(.leftMouseDown, p)
    spin(1)
    guard popup != nil else { mouse(.leftMouseUp, p); spin(0.2); throw FilingError("Hold did not open a palette.") }
    let cocoa = Palette.appKitPoint(p)
    let visible = NSScreen.screens.first { $0.frame.contains(cocoa) }!.visibleFrame
    let centreX = max(visible.minX + 160, min(cocoa.x, visible.maxX - 160))
    let centreY = max(visible.minY + 136, min(cocoa.y, visible.maxY - 136))
    let q = CGPoint(x: centreX, y: NSScreen.screens.first!.frame.maxY - centreY - 96)
    mouse(.leftMouseDragged, q)
    spin(0.12)
    guard hovered != nil, popup?.state.highlighted == 0 else {
        mouse(.leftMouseUp, p); spin(0.2); throw FilingError("Destination did not highlight on drag.")
    }
    mouse(.leftMouseUp, q)
    spin(0.25)
    guard moved, (try? FileIdentity(target.appendingPathComponent(file.lastPathComponent))) == id else { throw FilingError("The release did not move the fixture.") }
    try filing.undo()
    guard try FileIdentity(file) == id else { throw FilingError("Undo did not restore the fixture.") }
    print("PASS  Live Finder hit test, mouse hold, destination hover, release to move, and Undo")
}
_ = NSApplication.shared
do { try test() } catch { print(error.localizedDescription); exit(1) }
