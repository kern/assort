import Foundation

/// Runs a command-line tool.
struct Command {
    enum Failure: LocalizedError {
        case tookTooLong
        var errorDescription: String? { "The agent took too long. Try fewer files at a time, or a longer time limit." }
    }

    struct Result {
        let status: Int32
        let output: Data
        let errors: String
    }

    let tool: URL
    var arguments: [String] = []
    var input = ""
    var folder: URL?
    var timeLimit = 30.0
    /// Ends the tool as soon as it prints this line, for tools that would otherwise wait for more.
    var isDone: ((Data) -> Bool)?

    func run() async throws -> Result {
        let process = Process()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async { continuation.resume(with: Swift.Result { try self.run(process) }) }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private func run(_ process: Process) throws -> Result {
        try Task.checkCancellation()
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        // Codex restarts itself inside its sandbox, which fails if it was started through a link.
        process.executableURL = tool.resolvingSymlinksInPath()
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = Self.environment(for: tool)
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        signal(SIGPIPE, SIG_IGN) // the tool may quit before reading everything
        try process.run()

        var isLate = false
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + timeLimit)
        timer.setEventHandler { isLate = true; process.terminate() }
        timer.resume()
        defer { timer.cancel() }

        // Each pipe gets its own thread, because a full one would stop the tool.
        let group = DispatchGroup()
        var errors = Data()
        DispatchQueue.global().async(group: group) { errors = stderr.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: group) {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            if isDone == nil { try? stdin.fileHandleForWriting.close() }
        }
        var output = Data(), line = Data()
        while case let chunk = stdout.fileHandleForReading.availableData, !chunk.isEmpty {
            output.append(chunk)
            guard let isDone else { continue }
            line.append(chunk)
            while let end = line.firstIndex(of: 10) {
                if isDone(Data(line[line.startIndex..<end])) { process.terminate() }
                line = Data(line[line.index(after: end)...])
            }
        }
        process.waitUntilExit()
        group.wait()
        if isDone != nil { try? stdin.fileHandleForWriting.close() }
        if isLate { throw Failure.tookTooLong }
        return Result(status: process.terminationStatus, output: output, errors: String(decoding: errors, as: UTF8.self))
    }

    // MARK: Finding tools

    /// Apps don't get your shell's PATH, so look in the usual places.
    static let searchPaths: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let usual = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                     "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/bin"]
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        return (usual + path).map { URL(fileURLWithPath: $0) }
    }()

    static func find(_ name: String, in folders: [URL] = searchPaths) -> URL? {
        folders.map { $0.appendingPathComponent(name) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func environment(for tool: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // Tools installed with npm need to find node, which is usually beside them.
        environment["PATH"] = ([tool.deletingLastPathComponent().path] + searchPaths.map(\.path) + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
            .joined(separator: ":")
        environment["CLAUDECODE"] = nil // set when Assort is started from inside Claude Code
        return environment
    }
}
