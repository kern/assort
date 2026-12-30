import Foundation

struct AgentModel: Equatable, Identifiable {
    let id: String
    let name: String
    /// Lowest first. Empty if the model has no such setting.
    var efforts: [String] = []
    var isOlder = false
}

/// What the agent decided.
struct Plan: Decodable, Equatable {
    struct Move: Decodable, Equatable {
        let id: Int
        let topic: String
        let name: String
        let confidence: Int
        let reason: String
    }

    let moves: [Move]
}

struct AgentFailure: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

/// A command-line agent that can read files and answer with a plan. To support another one,
/// add a type here and list it in `all`.
protocol Agent {
    /// Shown in the panel.
    var name: String { get }
    /// The command to look for.
    var tool: String { get }
    /// Asks the tool which models this account can use.
    var listCommand: (arguments: [String], input: String, isAnswer: (Data) -> Bool) { get }
    func models(from output: Data) throws -> [AgentModel]
    /// Used until you pick a model.
    func standard(_ models: [AgentModel]) -> AgentModel?

    /// Must limit the agent to reading files inside the workspace.
    func arguments(model: AgentModel, effort: String?, workspace: Workspace) -> [String]
    func plan(from result: Command.Result, workspace: Workspace) throws -> Plan
}

enum Agents {
    static let all: [Agent] = [ClaudeCode(), Codex()]
    private static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"]

    static func sorted(_ efforts: [String]) -> [String] {
        efforts.sorted { (order.firstIndex(of: $0) ?? order.count) < (order.firstIndex(of: $1) ?? order.count) }
    }

    static func lines<T: Decodable>(_ type: T.Type, in output: Data) -> [T] {
        output.split(separator: 10).compactMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

// MARK: - Claude Code

struct ClaudeCode: Agent {
    let name = "Claude Code", tool = "claude"

    private struct Answer: Decodable {
        struct Outer: Decodable { let response: Inner? }
        struct Inner: Decodable { let models: [Model]? }
        struct Model: Decodable {
            let value: String
            let displayName: String
            let supportedEffortLevels: [String]?
            let overflow: Bool?
        }
        let type: String
        let response: Outer?
    }

    var listCommand: (arguments: [String], input: String, isAnswer: (Data) -> Bool) {
        (["-p", "--restricted", "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
          "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"],
         #"{"type":"control_request","request_id":"models","request":{"subtype":"initialize"}}"# + "\n",
         { (try? JSONDecoder().decode(Answer.self, from: $0))?.type == "control_response" })
    }

    func models(from output: Data) throws -> [AgentModel] {
        let models = Agents.lines(Answer.self, in: output).lazy.compactMap { $0.response?.response?.models }.first ?? []
        guard !models.isEmpty else { throw AgentFailure(message: "Claude Code didn't list any models. Run claude in a terminal to check that you're signed in.") }
        return models.filter { $0.value != "default" }.map {
            AgentModel(id: $0.value, name: $0.displayName, efforts: Agents.sorted($0.supportedEffortLevels ?? []), isOlder: $0.overflow == true)
        }
    }

    func standard(_ models: [AgentModel]) -> AgentModel? {
        models.first { $0.id.contains("sonnet") && !$0.isOlder } ?? models.first
    }

    func arguments(model: AgentModel, effort: String?, workspace: Workspace) -> [String] {
        // --restricted keeps the file tools inside the working folder.
        ["-p", "--restricted", "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
         "--tools", "Read,Glob,Grep", "--allowedTools", "Read,Glob,Grep",
         "--model", model.id] + (effort.map { ["--effort", $0] } ?? [])
            + ["--output-format", "json", "--json-schema", Workspace.schemaText]
    }

    func plan(from result: Command.Result, workspace: Workspace) throws -> Plan {
        struct Reply: Decodable {
            let is_error: Bool?
            let result: String?
            let structured_output: Plan?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: result.output)
        if let plan = reply?.structured_output, reply?.is_error != true { return plan }
        let detail = [reply?.result, result.errors].compactMap { $0 }.first { !$0.isEmpty } ?? "It gave no answer."
        throw AgentFailure(message: "Claude Code couldn't sort these files: \(detail.prefix(300))")
    }
}

// MARK: - Codex

struct Codex: Agent {
    let name = "Codex", tool = "codex"

    private struct Answer: Decodable {
        struct Result: Decodable { let data: [Model]? }
        struct Model: Decodable {
            struct Effort: Decodable { let reasoningEffort: String }
            let model: String
            let displayName: String
            let hidden: Bool?
            let isDefault: Bool?
            let supportedReasoningEfforts: [Effort]?
        }
        let id: Int?
        let result: Result?
    }

    var listCommand: (arguments: [String], input: String, isAnswer: (Data) -> Bool) {
        (["app-server"], """
        {"id":1,"method":"initialize","params":{"clientInfo":{"name":"assort","version":"1.0"}}}
        {"method":"initialized"}
        {"id":2,"method":"model/list","params":{}}

        """, { (try? JSONDecoder().decode(Answer.self, from: $0))?.id == 2 })
    }

    func models(from output: Data) throws -> [AgentModel] {
        let models = Agents.lines(Answer.self, in: output).first { $0.id == 2 }?.result?.data ?? []
        guard !models.isEmpty else { throw AgentFailure(message: "Codex didn't list any models. Run codex in a terminal to check that you're signed in.") }
        return models.filter { $0.hidden != true }.map {
            AgentModel(id: $0.model, name: $0.displayName, efforts: Agents.sorted(($0.supportedReasoningEfforts ?? []).map(\.reasoningEffort)))
        }
    }

    func standard(_ models: [AgentModel]) -> AgentModel? {
        // As accurate as Sol in our tests, and quicker. Luna is overconfident about odd files.
        ["terra", "sol"].lazy.compactMap { name in models.first { $0.id.contains(name) } }.first ?? models.first
    }

    func arguments(model: AgentModel, effort: String?, workspace: Workspace) -> [String] {
        // Codex's read-only sandbox can still read your whole disk, so use a stricter one:
        // the workspace and system files, with no writing and no network.
        let path = workspace.folder.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return ["exec", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--ephemeral", "--json",
                "-c", #"approval_policy="never""#,
                "-c", #"default_permissions="assort""#,
                "-c", #"permissions.assort.filesystem={":minimal"="read","\#(path)"="read"}"#,
                "-c", "permissions.assort.network={enabled=false}",
                "--web-search", "disabled", "--model", model.id]
            + (effort.map { ["--effort", $0] } ?? [])
            + workspace.images.map { "--image=\($0.path)" }
            + ["--output-schema", workspace.schema.path, "-o", workspace.answer.path, "-"]
    }

    func plan(from result: Command.Result, workspace: Workspace) throws -> Plan {
        if let data = try? Data(contentsOf: workspace.answer), let plan = try? JSONDecoder().decode(Plan.self, from: data) { return plan }
        struct Event: Decodable {
            struct Problem: Decodable { let message: String? }
            let message: String?
            let error: Problem?
            let type: String
        }
        let events = Agents.lines(Event.self, in: result.output).filter { $0.type == "error" || $0.type == "turn.failed" }
        let detail = events.last.flatMap { $0.error?.message ?? $0.message } ?? (result.errors.isEmpty ? "It gave no answer." : String(result.errors.suffix(300)))
        throw AgentFailure(message: "Codex couldn't sort these files: \(detail.prefix(300))")
    }
}
