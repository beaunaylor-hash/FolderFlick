import Foundation
import Darwin
import UniformTypeIdentifiers

struct FilingError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct FileIdentity: Codable, Equatable {
    let device: Int32
    let inode: UInt64
    let birthSeconds: Int
    let birthNanos: Int

    init(_ url: URL) throws {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else {
            throw FilingError("Choose an individual file in Finder.")
        }
        device = s.st_dev
        inode = s.st_ino
        birthSeconds = s.st_birthtimespec.tv_sec
        birthNanos = s.st_birthtimespec.tv_nsec
    }
}

struct FilingRecord: Codable {
    let from: URL
    let to: URL
    let identity: FileIdentity
    let date: Date
}

final class Filing {
    private struct State: Codable {
        var pins: [URL] = []
        var visits: [URL] = []
        var moves: [FilingRecord] = []
        var undo: FilingRecord?
    }

    private var state: State
    private var samples: [String: [FolderExamples]] = [:]
    private var sampledAt: [String: Date] = [:]
    private let sampleQueue = DispatchQueue(label: "org.folderflick.folder-examples", qos: .utility)
    private var sampling = false
    private let standardRoots: [URL]

    // Main-thread entry point. At most one directory tree is sampled at a time.
    func refreshExamples() {
        guard !sampling else { return }
        let roots = Array(state.visits.prefix(6)) + Array(state.pins.prefix(6)) +
            state.moves.prefix(10).map { $0.to.deletingLastPathComponent() } + standardRoots
        let active = Set(roots.map(\.path))
        samples = samples.filter { active.contains($0.key) }
        sampledAt = sampledAt.filter { active.contains($0.key) }
        guard let folder = roots.first(where: { Date().timeIntervalSince(sampledAt[$0.path] ?? .distantPast) > 120 }) else { return }
        sampling = true
        sampleQueue.async {
            let examples = FolderExamples.sample(folder)
            DispatchQueue.main.async {
                self.samples[folder.path] = examples
                self.sampledAt[folder.path] = Date()
                self.sampling = false
                self.refreshExamples()
            }
        }
    }

    private let defaults: UserDefaults
    private let key = "filing-history-v1"
    var pins: [URL] { state.pins }
    var lastMove: FilingRecord? { state.undo }

    init(defaults: UserDefaults = .standard, standardRoots: [URL]? = nil) {
        let directories: [FileManager.SearchPathDirectory] = [.documentDirectory, .musicDirectory, .moviesDirectory, .picturesDirectory]
        self.standardRoots = standardRoots ?? directories.compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
        self.defaults = defaults
        state = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: key) }
    }

    func togglePin(_ url: URL) {
        let folder = url.standardizedFileURL.resolvingSymlinksInPath()
        if state.pins.contains(where: { $0.path == folder.path }) {
            state.pins.removeAll { $0.path == folder.path }
        } else {
            state.pins.insert(folder, at: 0)
        }
        save()
    }

    func visit(_ url: URL) {
        let folder = url.standardizedFileURL.resolvingSymlinksInPath()
        guard state.visits.first?.path != folder.path else { return }
        state.visits.removeAll { $0.path == folder.path }
        state.visits.insert(folder, at: 0)
        state.visits = Array(state.visits.prefix(16))
        save()
    }

    // Classify by extension so suggesting a folder never needs to open a document.
    private static func usualDirectory(for ext: String) -> FileManager.SearchPathDirectory? {
        switch ext {
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt", "ods", "md", "csv":
            return .documentDirectory
        default:
            guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
            if type.conforms(to: .image) { return .picturesDirectory }
            if type.conforms(to: .audio) { return .musicDirectory }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .moviesDirectory }
            if type.conforms(to: .pdf) || type.conforms(to: .text) { return .documentDirectory }
            return nil
        }
    }

    private static func filingLabels(in name: String) -> Set<String> {
        let words = name.lowercased().split { !$0.isLetter }
        let labels = ["invoice", "receipt", "contract", "screenshot"]
        return Set(labels.filter { label in words.contains { $0 == label || $0 == label + "s" } })
    }

    func suggestions(for file: URL) -> [URL] {
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let sourceDevice = (try? FileIdentity(file))?.device
        var candidates: [String: (URL, Double)] = [:]
        func add(_ folder: URL, _ score: Double) {
            let path = folder.path
            if candidates[path] == nil || candidates[path]!.1 < score { candidates[path] = (folder, score) }
        }
        let ext = file.pathExtension.lowercased()
        let usual = Self.usualDirectory(for: ext)
        let labels = Self.filingLabels(in: file.deletingPathExtension().lastPathComponent)
        if let usual, let folder = FileManager.default.urls(for: usual, in: .userDomainMask).first {
            add(folder, 100)
        }
        for (i, folder) in state.pins.enumerated() { add(folder, 85 - Double(i)) }
        for (i, folder) in state.visits.enumerated() { add(folder, 50 - Double(i)) }

        let words = FolderExamples.words(file.deletingPathExtension().lastPathComponent)
        for examples in samples.values {
            for sample in examples where sample.folder.path != parent {
                if let score = sample.score(for: words, extension: ext) { add(sample.folder, score) }
            }
        }
        var evidence: [String: Double] = [:]
        for (i, move) in state.moves.enumerated() {
            let folder = move.to.deletingLastPathComponent()
            let pastExt = move.from.pathExtension.lowercased()
            let exact = !ext.isEmpty && pastExt == ext
            let related = usual != nil && Self.usualDirectory(for: pastExt) == usual
            guard exact || related else {
                add(folder, 60 - Double(i) / 2)
                continue
            }
            let sameParent = move.from.deletingLastPathComponent().path == parent
            let pastLabels = Self.filingLabels(in: move.from.deletingPathExtension().lastPathComponent)
            // A receipt and an invoice can both be PDFs but belong to different folders.
            if !labels.isEmpty && !pastLabels.isEmpty && labels.isDisjoint(with: pastLabels) {
                add(folder, 62)
                continue
            }
            let matchingLabel = !labels.isDisjoint(with: pastLabels)
            let ageWeight = 1 / (1 + Double(i) / 8)
            evidence[folder.path, default: 0] += ageWeight
            let pastWords = FolderExamples.words(move.from.deletingPathExtension().lastPathComponent)
            let repeatedWords = words.intersection(pastWords).subtracting(labels)
            let base: Double
            if !repeatedWords.isEmpty { base = 205 + Double(min(repeatedWords.count, 4)) }
            else if matchingLabel { base = 175 }
            else { base = exact ? 140 : 110 }
            let score = base + (sameParent ? 8 : 0) + ageWeight * 4
            add(folder, score)
        }
        for (path, count) in evidence {
            if let (folder, score) = candidates[path] { add(folder, score + min(count, 8)) }
        }
        if !labels.isEmpty {
            for (folder, score) in Array(candidates.values) {
                if !labels.isDisjoint(with: Self.filingLabels(in: folder.lastPathComponent)) {
                    add(folder, max(155, score) + 2)
                }
            }
        }
        for (i, dir) in [FileManager.SearchPathDirectory.documentDirectory, .downloadsDirectory, .desktopDirectory, .picturesDirectory, .musicDirectory, .moviesDirectory].enumerated() {
            if let url = FileManager.default.urls(for: dir, in: .userDomainMask).first { add(url, 3 - Double(i)) }
        }
        return candidates.values.sorted { $0.1 == $1.1 ? $0.0.path < $1.0.path : $0.1 > $1.1 }
            .map { $0.0 }.filter { folder in
                var info = stat()
                return folder.path != parent && stat(folder.path, &info) == 0
                    && info.st_mode & S_IFMT == S_IFDIR && (sourceDevice == nil || info.st_dev == sourceDevice)
                    && FileManager.default.isWritableFile(atPath: folder.path)
            }.prefix(4).map { $0 }
    }

    private func relocate(_ from: URL, _ to: URL) throws {
        guard renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 else {
            switch errno {
            case EEXIST: throw FilingError("A file named “\(to.lastPathComponent)” already exists in \(to.deletingLastPathComponent().lastPathComponent).")
            case EXDEV: throw FilingError("Choose a folder on the same volume as this file.")
            default: throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    func move(_ file: URL, into folder: URL, expecting identity: FileIdentity) throws {
        guard try FileIdentity(file) == identity else { throw FilingError("The selected file changed. Select it again.") }
        let target = folder.appendingPathComponent(file.lastPathComponent)
        try relocate(file, target)
        let record = FilingRecord(from: file, to: target, identity: identity, date: Date())
        state.moves.insert(record, at: 0)
        state.moves = Array(state.moves.prefix(64))
        state.undo = record
        save()
    }

    func undo() throws {
        guard let record = state.undo else { return }
        guard (try? FileIdentity(record.to)) == record.identity else { throw FilingError("The moved file was replaced, renamed, or moved again.") }
        try relocate(record.to, record.from)
        state.undo = nil
        state.moves.removeAll { $0.date == record.date && $0.to == record.to }
        save()
    }
}
