import AppKit
import ApplicationServices

final class FolderFlick: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let filing = Filing()
    private let gesture = HoldGesture()
    private var status: NSStatusItem!
    private var palette: Palette?
    private var held: (URL, FileIdentity)?
    private var timer: Timer?
    private var busy = false

    func applicationDidFinishLaunching(_ note: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "folder.badge.arrowshape.forward", accessibilityDescription: "FolderFlick")
            ?? NSImage(systemSymbolName: "folder", accessibilityDescription: "FolderFlick")
        status.button?.toolTip = "FolderFlick"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        gesture.prepare = { [weak self] file in
            self?.filing.visit(file.deletingLastPathComponent())
            self?.filing.refreshExamples()
        }
        gesture.present = { [weak self] file, point in
            guard let self, !self.busy, let identity = try? FileIdentity(file) else { return false }
            self.held = (file, identity)
            self.palette = Palette(file: file, folders: self.filing.suggestions(for: file), at: point)
            return true
        }
        gesture.hover = { [weak self] point in self?.palette?.hover(point) }
        gesture.release = { [weak self] point in
            guard let self else { return }
            let target = self.palette?.finish(point)
            let source = self.held
            self.palette = nil
            self.held = nil
            if let target, let (file, id) = source {
                DispatchQueue.main.async { self.choose(target, file, id) }
            }
        }
        gesture.start()
        filing.refreshExamples()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.palette == nil, !self.busy else { return }
            self.gesture.start()
            if self.gesture.isRunning, let folder = FinderHit.currentWindowFolder() { self.filing.visit(folder) }
            self.filing.refreshExamples()
        }
        if !UserDefaults.standard.bool(forKey: "shown-intro") {
            UserDefaults.standard.set(true, forKey: "shown-intro")
            DispatchQueue.main.async { self.intro() }
        }
    }

    @objc private func intro() {
        let alert = NSAlert()
        alert.messageText = "Hold a file to move it"
        alert.informativeText = "In Finder, hold one file still until four folders appear around it. Slide onto one and release. Release in the centre or outside the folders to cancel. Undo is in the FolderFlick menu."
        if !gesture.isRunning {
            alert.informativeText += "\n\nEnable FolderFlick in Accessibility to use the hold gesture. You can also use Move a File from the menu bar."
            alert.addButton(withTitle: "Enable Finder Gesture…")
            alert.addButton(withTitle: "Later")
        } else { alert.addButton(withTitle: "Got It") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, !gesture.isRunning { enable() }
    }

    @objc private func enable() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { gesture.start() }
        else if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ task: Selector?) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: task, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
            return entry
        }
        _ = item("FolderFlick", nil)
        if !gesture.isRunning { _ = item("Enable Finder Gesture…", #selector(enable)) }
        _ = item("Move a File…", #selector(pickFile))
        if let move = filing.lastMove { _ = item("Undo Move of “\(move.from.lastPathComponent)”", #selector(undoMove)) }
        menu.addItem(.separator())
        _ = item("Pin a Folder…", #selector(pin))
        for folder in filing.pins {
            let entry = item("Unpin \((folder.path as NSString).abbreviatingWithTildeInPath)", #selector(unpin(_:)))
            entry.representedObject = folder
        }
        menu.addItem(.separator())
        _ = item("How to Use FolderFlick", #selector(intro))
        _ = item("Quit FolderFlick", #selector(quit))
    }

    private func picker(_ prompt: String, directories: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    @objc private func pickFile() {
        busy = true
        defer { busy = false }
        guard let file = picker("Select File", directories: false) else { return }
        do {
            let identity = try FileIdentity(file)
            let menu = NSMenu(title: "Move \(file.lastPathComponent)")
            for folder in filing.suggestions(for: file) {
                let item = menu.addItem(withTitle: (folder.path as NSString).abbreviatingWithTildeInPath, action: #selector(menuDestination(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = folder
            }
            let browse = menu.addItem(withTitle: "Choose another folder…", action: #selector(menuDestination(_:)), keyEquivalent: "")
            browse.target = self
            held = (file, identity)
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            held = nil
        } catch { report(error) }
    }

    @objc private func menuDestination(_ item: NSMenuItem) {
        guard let (url, id) = held else { return }
        let target: Destination = (item.representedObject as? URL).map(Destination.folder) ?? .browse
        DispatchQueue.main.async { self.choose(target, url, id) }
    }

    private func choose(_ target: Destination, _ file: URL, _ identity: FileIdentity) {
        busy = true
        defer { busy = false }
        let folder: URL
        switch target {
        case .folder(let url): folder = url
        case .browse:
            guard let picked = picker("Move Here", directories: true) else { return }
            folder = picked
        }
        do {
            try filing.move(file, into: folder, expecting: identity)
            status.button?.toolTip = "Moved \(file.lastPathComponent) to \(folder.lastPathComponent)"
        } catch { report(error) }
    }

    @objc private func undoMove() {
        do { try filing.undo(); status.button?.toolTip = "Move undone" } catch { report(error) }
    }

    @objc private func pin() {
        guard let folder = picker("Pin Folder", directories: true),
              !filing.pins.contains(where: { $0.path == folder.resolvingSymlinksInPath().standardizedFileURL.path }) else { return }
        filing.togglePin(folder)
    }
    @objc private func unpin(_ item: NSMenuItem) { if let u = item.representedObject as? URL { filing.togglePin(u) } }
    @objc private func quit() { NSApp.terminate(nil) }
    private func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "FolderFlick"
        alert.informativeText = error.localizedDescription
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = FolderFlick()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
