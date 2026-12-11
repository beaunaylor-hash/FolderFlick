import Foundation

// A bounded, in-memory sample of filenames. Reading directory entries never opens file contents.
struct FolderExamples {
    let folder: URL
    private var extensions: [String: Int] = [:]
    private var namesByWord: [String: Set<Int>] = [:]
    private var fileCount = 0
    private let folderWords: Set<String>

    private static let generic: Set<String> = [
        "the", "and", "for", "from", "untitled", "copy", "final", "draft", "version", "edit", "edited",
        "new", "old", "export", "exports", "project", "audio", "video", "photo", "image", "img", "dsc",
        "file", "document", "recording", "track", "mix", "master", "render", "take", "wav", "mp3", "pdf"
    ]

    static func words(_ name: String) -> Set<String> {
        let text = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let tokens = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(tokens.filter { word in
            word.count >= 3 && word.contains(where: { $0.isLetter }) &&
            !generic.contains(word) && !(word.first == "v" && word.dropFirst().allSatisfy { $0.isNumber })
        })
    }

    private init(_ folder: URL) {
        self.folder = folder
        folderWords = Self.words(folder.lastPathComponent)
    }

    func score(for words: Set<String>, extension ext: String) -> Double? {
        var matches: [Int: Int] = [:]
        for word in words {
            for id in namesByWord[word] ?? [] { matches[id, default: 0] += 1 }
        }
        let extCount = extensions[ext, default: 0]
        let folderMatches = folderWords.intersection(words).count
        let strongest = matches.values.max() ?? 0
        if strongest > 0 || folderMatches > 0 {
            return 155 + Double(min(strongest, 4) * 10 + min(folderMatches, 3) * 7 +
                                min(matches.count, 4) * 2 + min(extCount, 4))
        }
        // A folder with a consistent file type is a useful fallback even for a new filename.
        if !ext.isEmpty, extCount >= 3, Double(extCount) / Double(max(1, fileCount)) >= 0.7 {
            return 90 + Double(min(extCount, 7))
        }
        return nil
    }

    static func sample(_ root: URL) -> [FolderExamples] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        let ignored = Set(["Library", "node_modules", "DerivedData", "Pods", "Caches", "vendor"])
        func read(_ folder: URL, collectChildren: Bool) -> (FolderExamples, [URL]) {
            var sample = FolderExamples(folder)
            var children: [URL] = []
            guard let entries = manager.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                                                   options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else {
                return (sample, children)
            }
            for case let url as URL in entries.prefix(384) {
                guard let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink != true,
                      info.isPackage != true else { continue }
                if info.isRegularFile == true {
                    let id = sample.fileCount
                    sample.fileCount += 1
                    sample.extensions[url.pathExtension.lowercased(), default: 0] += 1
                    for word in words(url.deletingPathExtension().lastPathComponent) {
                        sample.namesByWord[word, default: []].insert(id)
                    }
                } else if collectChildren, info.isDirectory == true, children.count < 40,
                          !ignored.contains(url.lastPathComponent) { children.append(url) }
            }
            return (sample, children)
        }

        guard root.path != "/", root.path != "/Volumes",
              (try? root.resourceValues(forKeys: [.isPackageKey]).isPackage) != true else { return [] }
        let (parent, children) = read(root, collectChildren: true)
        return [parent] + children.map { read($0, collectChildren: false).0 }
    }
}
