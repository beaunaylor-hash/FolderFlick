import AppKit

struct CheckFailed: Error { let reason: String }

func check(_ ok: Bool, _ reason: String) throws {
    if !ok { throw CheckFailed(reason: reason) }
}

func mustReject(_ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw CheckFailed(reason: "Unexpectedly accepted a conflicting operation")
}

func run() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "FolderFlick.tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: root); prefs.removePersistentDomain(forName: suite) }
    let folders = ["Inbox", "Invoices", "Trips", "Pinned", "Gone"].map { root.appendingPathComponent($0, isDirectory: true) }
    for folder in folders { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    let file = folders[0].appendingPathComponent("Example.pdf")
    let dest = folders[1].appendingPathComponent(file.lastPathComponent)
    let bytes = Data("fixture".utf8)
    try bytes.write(to: file)
    let id = try FileIdentity(file)
    let filing = Filing(defaults: prefs, standardRoots: [])
    filing.visit(folders[1])
    filing.visit(folders[2])
    filing.visit(folders[0])
    let unknown = folders[0].appendingPathComponent("Sample.unclassified-test")
    try check(filing.suggestions(for: unknown).first?.path == folders[2].path, "Recent folders for unknown types")
    for (ext, dir) in [("PDF", FileManager.SearchPathDirectory.documentDirectory), ("HEIC", .picturesDirectory), ("mp3", .musicDirectory), ("mov", .moviesDirectory)] {
        let probe = folders[0].appendingPathComponent("Example." + ext)
        let expected = fm.urls(for: dir, in: .userDomainMask)[0]
        try check(filing.suggestions(for: probe).first?.path == expected.path, "Default for " + ext)
    }
    let invoice = folders[0].appendingPathComponent("Invoice-241.pdf")
    try check(filing.suggestions(for: invoice).first?.path == folders[1].path, "Relevant recent folder name")
    try check(!filing.suggestions(for: file).contains { $0.path == folders[0].path }, "Source exclusion")
    filing.togglePin(folders[3])
    try check(filing.suggestions(for: unknown).first?.path == folders[3].path, "Pin")
    filing.togglePin(folders[3])
    filing.visit(folders[4])
    try fm.removeItem(at: folders[4])
    try check(!filing.suggestions(for: file).contains { $0.path == folders[4].path }, "Stale folder")
    try bytes.write(to: dest)
    try mustReject { try filing.move(file, into: folders[1], expecting: id) }
    try check(fm.fileExists(atPath: file.path), "Collision preserved source")
    try fm.removeItem(at: dest)
    try filing.move(file, into: folders[1], expecting: id)
    try check(try Data(contentsOf: dest) == bytes && !fm.fileExists(atPath: file.path), "Move")
    let reload = Filing(defaults: prefs, standardRoots: [])
    try check(reload.suggestions(for: file).first?.path == folders[1].path, "Learned destination")
    let song = folders[0].appendingPathComponent("Song.wav")
    try bytes.write(to: song)
    let songID = try FileIdentity(song)
    let separatePrefs = Filing(defaults: prefs, standardRoots: [])
    try separatePrefs.move(song, into: folders[2], expecting: songID)
    try check(separatePrefs.suggestions(for: folders[0].appendingPathComponent("Other.mp3")).first?.path == folders[2].path, "Learned audio folder across extensions")
    try check(separatePrefs.suggestions(for: file).first?.path == folders[1].path, "Newer unrelated move cannot displace learned PDF destination")
    try separatePrefs.undo()
    try bytes.write(to: file)
    try mustReject { try reload.undo() }
    try fm.removeItem(at: file)
    try reload.undo()
    try check(try FileIdentity(file) == id && reload.lastMove == nil, "Undo after relaunch")
    try reload.move(file, into: folders[1], expecting: id)
    try fm.moveItem(at: dest, to: folders[2].appendingPathComponent("original.pdf"))
    try bytes.write(to: dest)
    try mustReject { try reload.undo() }
    try check(fm.fileExists(atPath: dest.path), "Undo preserves replacement")
    try mustReject { try reload.move(dest, into: folders[0], expecting: id) }
    print("PASS  Ranking, pins, stale folders, learned moves, persistence, collision handling and guarded Undo")

    // Neither project has been pinned or used for a FolderFlick move.
    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let studio = projects.appendingPathComponent("Studio A", isDirectory: true)
    let live = projects.appendingPathComponent("Live B", isDirectory: true)
    for folder in [studio, live] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    for version in 1...3 {
        try bytes.write(to: studio.appendingPathComponent("Atlas mix v\(version).wav"))
        try bytes.write(to: live.appendingPathComponent("Beacon mix v\(version).wav"))
    }
    filing.visit(projects)
    filing.refreshExamples()
    let atlas = folders[0].appendingPathComponent("Atlas mix v4.wav")
    let beacon = folders[0].appendingPathComponent("Beacon mix v4.wav")
    let deadline = Date().addingTimeInterval(5)
    while filing.suggestions(for: atlas).first?.lastPathComponent != "Studio A", Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    try check(filing.suggestions(for: atlas).first?.lastPathComponent == "Studio A", "Atlas matches existing filenames")
    try check(filing.suggestions(for: beacon).first?.lastPathComponent == "Live B", "Same extension, different project")
    try check(FolderExamples.words("FINAL mix v02") == [], "Generic version labels do not identify a project")
    print("PASS  Two WAV files recommend different project folders based on existing filenames")

    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { throw CheckFailed(reason: "Palette test requires a display") }
    let point = CGPoint(x: screen.visibleFrame.midX, y: screen.frame.maxY - screen.visibleFrame.midY)
    let directions = [CGPoint(x: 0, y: -96), CGPoint(x: 96, y: 0), CGPoint(x: 0, y: 96), CGPoint(x: -96, y: 0)]
    let choices = Array(folders.prefix(4))
    for (i, offset) in directions.enumerated() {
        let palette = Palette(file: file, folders: choices, at: point)
        let target = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
        palette.hover(target)
        try check(palette.state.highlighted == i, "Folder hover in direction \(i)")
        guard case .folder(let folder) = palette.finish(target), folder == choices[i] else { throw CheckFailed(reason: "Directional release") }
    }
    let cancel = Palette(file: file, folders: choices, at: point)
    try check(cancel.finish(point) == nil, "Release in centre cancels")
    let more = Palette(file: file, folders: [folders[1]], at: point)
    guard case .browse = more.finish(CGPoint(x: point.x + 96, y: point.y)) else { throw CheckFailed(reason: "Vacant target opens picker") }
    try check(filing.suggestions(for: file).count == 4, "Four suggestions")
    print("PASS  Four cardinal targets, hover, release, neutral centre, and folder chooser")
}
do { try run() } catch { print("FAIL  \(error)"); exit(1) }
