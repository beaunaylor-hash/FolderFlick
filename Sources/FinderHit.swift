import AppKit
import ApplicationServices

private func axValue(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}

private func axElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func fileURL(_ value: CFTypeRef?) -> URL? {
    if let u = value as? URL, u.isFileURL { return u }
    if let s = value as? String, let u = URL(string: s), u.isFileURL { return u }
    return nil
}

enum FinderHit {
    case file(URL)
    case names(Set<String>)

    static func currentWindowFolder() -> URL? {
        guard let finder = NSWorkspace.shared.frontmostApplication, finder.bundleIdentifier == "com.apple.finder" else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        guard let window = axElement(axValue(app, kAXFocusedWindowAttribute)),
              let folder = fileURL(axValue(window, kAXDocumentAttribute)),
              (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return folder
    }

    static func at(_ point: CGPoint) -> FinderHit? {
        let system = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" else { return nil }

        var names: Set<String> = []
        var item = false
        func readItem(_ node: AXUIElement) -> URL? {
            for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                if let text = axValue(node, key) as? String, !text.isEmpty { names.insert(text) }
            }
            if let u = fileURL(axValue(node, kAXURLAttribute)), (try? FileIdentity(u)) != nil { return u }
            return nil
        }
        for _ in 0..<7 {
            let role = axValue(element, kAXRoleAttribute) as? String ?? ""
            if ["AXWindow", "AXScrollArea", "AXOutline", "AXList", "AXTable", "AXToolbar", "AXSplitGroup", "AXBrowser"].contains(role) { break }
            if ["AXCell", "AXRow", "AXImage", "AXStaticText", "AXTextField", "AXButton"].contains(role) { item = true }
            if let u = readItem(element) { return .file(u) }
            if ["AXRow", "AXCell"].contains(role) {
                for cell in (axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(2) {
                    if let u = readItem(cell) { return .file(u) }
                    for child in (axValue(cell, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(3) {
                        if let u = readItem(child) { return .file(u) }
                    }
                }
                // Metadata cells contain dates or sizes. Their row also owns the filename cell.
                if role == "AXRow" { break }
            }
            guard let parent = axElement(axValue(element, kAXParentAttribute)) else { break }
            element = parent
        }
        return item && !names.isEmpty ? .names(names) : nil
    }

    // Some Finder views expose a label without a file URL. Match that label to the selection.
    static func selectedFile(matching names: Set<String>, completion: @escaping (URL?) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
        with timeout of 3 seconds
            tell application "Finder"
                set picked to selection
                if (count of picked) is not 1 then return ""
                return POSIX path of ((item 1 of picked) as alias)
            end tell
        end timeout
        """]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            var path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if path.last == "\n" { path.removeLast() }
            var matched: URL?
            if process.terminationStatus == 0, path.hasPrefix("/") {
                let u = URL(fileURLWithPath: path)
                let labels = [u.lastPathComponent, FileManager.default.displayName(atPath: path)]
                if labels.contains(where: names.contains), (try? FileIdentity(u)) != nil { matched = u }
            }
            let result = matched
            DispatchQueue.main.async { completion(result) }
        }
        do { try process.run() } catch { completion(nil) }
    }
}
