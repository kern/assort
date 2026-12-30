import Foundation

@MainActor var failures = 0

@MainActor func check(_ condition: Bool, _ name: String) {
    print(condition ? "ok    \(name)" : "FAIL  \(name)")
    if !condition { failures += 1 }
}

/// A temporary home folder, with pretend agents installed in it.
@MainActor final class PretendMac {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("assort-tests-\(UUID().uuidString)").resolvingSymlinksInPath()
    let defaults = UserDefaults(suiteName: "io.kern.assort.tests")!
    var bin: URL { home.appendingPathComponent("bin") }
    var topics: URL { home.appendingPathComponent("Documents/Assort") }

    init(tools: [String] = ["claude"]) throws {
        defaults.removePersistentDomain(forName: "io.kern.assort.tests")
        for folder in ["Desktop", "Downloads", "bin"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for tool in tools {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "scripts/mock-agent.py"), to: bin.appendingPathComponent(tool))
        }
    }

    func remove() { try? FileManager.default.removeItem(at: home) }

    func model(asksFirst: Bool = false) async -> AssortModel {
        let model = AssortModel(defaults: defaults, home: home, support: home.appendingPathComponent("support"), toolFolders: [bin], schedules: false)
        if model.settings.asksFirst != asksFirst { model.settings.asksFirst = asksFirst }
        model.settings.manualAge = Span(amount: 0, unit: .hours)
        await model.findAgents()
        return model
    }

    /// Writes a file that was last changed a while ago, so it isn't mistaken for one in use.
    @discardableResult
    func write(_ path: String, _ text: String = "", minutesOld: Double = 60) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60 * minutesOld)], ofItemAtPath: url.path)
        return url
    }

    func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path) }
    func text(_ path: String) -> String? { try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }
    func fault(_ fault: String) throws { try fault.write(to: bin.appendingPathComponent("fault"), atomically: true, encoding: .utf8) }

    struct Call: Decodable {
        let arguments: [String]
        let request: String
        let folder: String
        let seen: [String: [String]]

        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
    }

    var calls: [Call] { Agents.lines(Call.self, in: Data((text("bin/calls") ?? "").utf8)) }
}

@MainActor func withMac(tools: [String] = ["claude"], _ body: (PretendMac) async throws -> Void) async throws {
    let mac = try PretendMac(tools: tools)
    defer { mac.remove() }
    try await body(mac)
}
