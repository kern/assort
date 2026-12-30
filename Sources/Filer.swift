import Foundation

/// A file waiting to be sorted.
struct WaitingFile: Equatable {
    let url: URL
    let added: Date
    let bytes: Int
    /// The site it was downloaded from, if macOS recorded one.
    var site: String?
}

/// A folder that files are sorted into.
struct Topic: Identifiable, Hashable {
    let name: String
    /// What belongs here, in your words.
    var about = ""
    /// How many files and folders are in it.
    var count = 0
    var id: String { name }
}

/// Where a file should go. Kept until you accept or dismiss it.
struct Suggestion: Codable, Identifiable, Equatable {
    var id = UUID()
    let file: URL
    var topic: String
    var name: String
    let reason: String
    /// From 0 to 100.
    let confidence: Int
}

/// Files moved together, so they can be put back together.
struct Batch: Codable, Equatable {
    struct Move: Codable, Equatable {
        let from: URL
        let to: URL
    }

    let date: Date
    var moves: [Move] = []
    var newFolders: [URL] = []
}

/// The only code that touches your files. It moves them, and never deletes or
/// overwrites them.
enum Filer {
    enum Failure: LocalizedError {
        case noAccess(URL), missing(URL), gone(URL)
        var errorDescription: String? {
            switch self {
            case .noAccess(let url): "Assort isn't allowed to open \(url.lastPathComponent). Allow it under Files & Folders in Privacy & Security settings."
            case .missing(let url): "The folder \(url.lastPathComponent) doesn't exist any more. Choose another in the panel."
            case .gone(let url): "\(url.lastPathComponent) has been moved or deleted."
            }
        }
    }

    private static let files = FileManager.default

    // MARK: Looking

    /// Sortable files directly inside a folder that were added at least `age` seconds ago.
    static func waiting(in folder: URL, age: Double, now: Date = .now) throws -> [WaitingFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .addedToDirectoryDateKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]
        return try contents(of: folder, keys: keys).compactMap { url in
            guard Policy.isSortable(url.lastPathComponent), let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            let added = values.addedToDirectoryDate ?? values.creationDate ?? .distantPast
            // Something still being written isn't ready, whatever its age.
            let isBusy = values.contentModificationDate.map { now.timeIntervalSince($0) < 10 } ?? false
            guard now.timeIntervalSince(added) >= age, !isBusy else { return nil }
            return WaitingFile(url: url, added: added, bytes: values.fileSize ?? 0, site: site(of: url))
        }
        .sorted { $0.added > $1.added }
    }

    /// Topics are the folders directly inside the topics folder.
    static func topics(in root: URL) -> [Topic] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        return ((try? contents(of: root, keys: keys)) ?? []).filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isDirectory == true && values?.isPackage == false
        }
        .map { Topic(name: $0.lastPathComponent, about: (try? String(contentsOf: about($0), encoding: .utf8)) ?? "",
                     count: ((try? contents(of: $0, keys: [])) ?? []).count) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Makes the topic if it's new. The description is a hidden file in its folder, so
    /// it's kept when the folder is renamed or moved to another Mac.
    static func save(_ topic: Topic, in root: URL) throws {
        let folder = root.appendingPathComponent(topic.name, isDirectory: true), file = about(folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = topic.about.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        } else {
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    private static func about(_ folder: URL) -> URL { folder.appendingPathComponent(".assort-topic.txt") }

    static func contents(of folder: URL, keys: Set<URLResourceKey>) throws -> [URL] {
        do {
            return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw Failure.noAccess(folder)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw Failure.missing(folder)
        }
    }

    private static func site(of url: URL) -> String? {
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ getxattr(url.path, name, $0.baseAddress, size, 0, 0) }) == size,
              let links = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return nil }
        // Only the site's name: full links can contain private tokens.
        return links.lazy.compactMap { URL(string: $0)?.host() }.first
    }

    // MARK: Moving

    static func move(_ suggestion: Suggestion, into root: URL, batch: inout Batch) throws {
        guard files.fileExists(atPath: suggestion.file.path) else { throw Failure.gone(suggestion.file) }
        let folder = root.appendingPathComponent(suggestion.topic, isDirectory: true)
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            batch.newFolders.append(folder)
        }
        let target = freeSpot(folder.appendingPathComponent(suggestion.name))
        try files.moveItem(at: suggestion.file, to: target)
        batch.moves.append(.init(from: suggestion.file, to: target))
    }

    /// Puts files back, and removes folders that were made for them if they're empty.
    /// Returns where the files ended up.
    static func undo(_ batch: Batch) throws -> [URL] {
        var restored: [URL] = []
        for move in batch.moves.reversed() where files.fileExists(atPath: move.to.path) {
            try files.createDirectory(at: move.from.deletingLastPathComponent(), withIntermediateDirectories: true)
            let target = freeSpot(move.from)
            try files.moveItem(at: move.to, to: target)
            restored.append(target)
        }
        for folder in batch.newFolders { rmdir(folder.path) } // fails, harmlessly, unless empty
        return restored
    }

    /// Adds a number if something already has the name.
    private static func freeSpot(_ url: URL) -> URL {
        let type = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        var spot = url, number = 2
        while (try? files.attributesOfItem(atPath: spot.path)) != nil {
            spot = url.deletingLastPathComponent().appendingPathComponent(type.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(type)")
            number += 1
        }
        return spot
    }
}
