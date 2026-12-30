import AppKit
import ServiceManagement

/// An agent found on this Mac, and the models it offers.
struct InstalledAgent: Identifiable {
    let agent: Agent
    let tool: URL
    var models: [AgentModel] = []
    var problem: String?
    var id: String { agent.name }
}

@MainActor
final class AssortModel: ObservableObject {
    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "settings") }
            if settings.topics != oldValue.topics { refreshTopics() }
        }
    }
    @Published private(set) var agents: [InstalledAgent] = []
    @Published private(set) var topics: [Topic] = []
    @Published private(set) var suggestions: [Suggestion] = []
    /// The newest is last.
    @Published private(set) var history: [Batch] = []
    /// What's happening now, or nil when idle.
    @Published private(set) var activity: String?
    @Published private(set) var message: String?
    @Published private(set) var opensAtLogin = false
    // Kept here rather than in @State, which needs a full Xcode install to compile.
    @Published var page = Page.topics { didSet { saveDrafts() } }
    /// Topic descriptions being typed, by topic name.
    @Published var drafts: [String: String] = [:]
    /// The suggestion whose new topic is being named, and the name so far.
    @Published private(set) var naming: Suggestion.ID?
    @Published var namingText = ""
    @Published var topicSearch = ""
    @Published var topicOrder = [KeyPathComparator(\Topic.name, comparator: .localizedStandard)]
    @Published var selectedTopics: Set<Topic.ID> = []
    @Published var newTopicName = ""
    @Published var newTopicAbout = ""

    /// Everything that must survive a relaunch, apart from settings.
    private struct Saved: Codable {
        var suggestions: [Suggestion] = []
        var history: [Batch] = []
        /// Files you've dismissed or put back. Scheduled runs leave them alone.
        var skipped: Set<String> = []
    }

    /// The window's tabs.
    enum Page { case topics, settings }

    private let defaults: UserDefaults
    private let support: URL
    private let toolFolders: [URL]
    private var skipped: Set<String> = []
    private var run: Task<Void, Never>?

    /// Tests pass temporary folders and pretend tools, and turn off `schedules` to call `tick` themselves.
    init(defaults: UserDefaults = .standard, home: URL = FileManager.default.homeDirectoryForCurrentUser,
         support: URL = URL.applicationSupportDirectory.appendingPathComponent("Assort"),
         toolFolders: [URL] = Command.searchPaths, schedules: Bool = true) {
        self.defaults = defaults
        self.support = support
        self.toolFolders = toolFolders
        let screenshots = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        settings = defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
            ?? .standard(home: home, screenshots: schedules ? screenshots : nil)
        if let data = try? Data(contentsOf: stateFile), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            (suggestions, history, skipped) = (saved.suggestions, saved.history, saved.skipped)
        }
        refreshTopics()
        guard schedules else { return }
        Task { await findAgents() }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.tick() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Agents

    var agent: InstalledAgent? { agents.first { $0.id == settings.agent } ?? agents.first }

    var model: AgentModel? {
        guard let agent else { return nil }
        return agent.models.first { $0.id == settings.model && agent.id == settings.agent } ?? agent.agent.standard(agent.models)
    }

    var effort: String? {
        guard let model else { return nil }
        return model.efforts.first { $0 == settings.effort } ?? model.efforts.first
    }

    func choose(_ model: AgentModel, from agent: InstalledAgent) {
        settings.agent = agent.id
        settings.model = model.id
    }

    /// Looks for the tools again and asks each which models it has.
    func findAgents() async {
        var found: [InstalledAgent] = []
        for agent in Agents.all {
            guard let tool = Command.find(agent.tool, in: toolFolders) else { continue }
            found.append(agents.first { $0.id == agent.name && $0.tool == tool } ?? InstalledAgent(agent: agent, tool: tool))
        }
        agents = found
        await withTaskGroup(of: Void.self) { group in
            for installed in found { group.addTask { await self.loadModels(installed) } }
        }
    }

    private func loadModels(_ installed: InstalledAgent) async {
        let list = installed.agent.listCommand
        var updated = installed
        do {
            let result = try await Command(tool: installed.tool, arguments: list.arguments, input: list.input,
                                           folder: FileManager.default.temporaryDirectory, isDone: list.isAnswer).run()
            updated.models = try installed.agent.models(from: result.output)
            updated.problem = nil
        } catch {
            updated.problem = error.localizedDescription
        }
        if let index = agents.firstIndex(where: { $0.id == installed.id }) { agents[index] = updated }
    }

    // MARK: Schedule

    var isWorking: Bool { activity != nil }

    var lastRun: Date? {
        get { defaults.object(forKey: "lastRun") as? Date }
        set { defaults.set(newValue, forKey: "lastRun") }
    }

    var nextRun: Date { max(.now, (lastRun ?? .distantPast).addingTimeInterval(settings.interval.seconds)) }

    func toggle() {
        settings.isOn.toggle()
        if settings.isOn { tick() } else { cancel() }
    }

    /// Runs if it's time. A run missed while the Mac was asleep happens soon after it wakes.
    @discardableResult
    func tick(now: Date = .now) -> Task<Void, Never>? {
        guard settings.isOn, !isWorking, !agents.isEmpty,
              Policy.isDue(last: lastRun, interval: settings.interval.seconds, now: now) else { return nil }
        lastRun = now
        return start(age: settings.age, includesSkipped: false) { succeeded in
            // After a failure, such as a usage limit, try again in an hour rather than waiting a whole day.
            if !succeeded { self.lastRun = now.addingTimeInterval(min(0, 3_600 - self.settings.interval.seconds)) }
        }
    }

    /// Sorts everything old enough, including files you dismissed before.
    @discardableResult
    func sortNow() -> Task<Void, Never>? { start(age: settings.manualAge, includesSkipped: true) }

    func cancel() { run?.cancel() }

    private func start(age: Span, includesSkipped: Bool, then finish: @escaping (Bool) -> Void = { _ in }) -> Task<Void, Never>? {
        guard !isWorking else { return nil }
        saveDrafts()
        activity = "Looking for files…"
        message = nil
        let task = Task {
            var succeeded = true
            do {
                try await sort(age: age, includesSkipped: includesSkipped)
            } catch {
                succeeded = Task.isCancelled // stopping it yourself isn't a failure
                if !Task.isCancelled { message = error.localizedDescription }
            }
            activity = nil
            run = nil
            save()
            finish(succeeded)
        }
        run = task
        return task
    }

    // MARK: Sorting

    private func sort(age: Span, includesSkipped: Bool) async throws {
        if agents.isEmpty || model == nil { await findAgents() }
        guard let agent else { throw AgentFailure(message: "Install Claude Code or Codex to sort files.") }
        guard let model else { throw AgentFailure(message: agent.problem ?? "\(agent.id) didn't list any models.") }
        let settings = settings, effort = effort

        // A problem with one folder shouldn't stop the others.
        var files: [WaitingFile] = [], problem: Error?
        for source in settings.sources {
            do { files += try Filer.waiting(in: source, age: age.seconds) } catch { problem = problem ?? error }
        }
        suggestions.removeAll { !FileManager.default.fileExists(atPath: $0.file.path) }
        let pending = Set(suggestions.map(\.file.path))
        files.removeAll { pending.contains($0.url.path) || (!includesSkipped && skipped.contains($0.url.path)) }

        let size = max(1, settings.filesPerRequest)
        for start in stride(from: 0, to: files.count, by: size) {
            try Task.checkCancellation()
            let group = Array(files[start..<min(start + size, files.count)])
            activity = files.count == 1 ? "Looking at 1 file…" : "Looking at \(start + 1)–\(start + group.count) of \(files.count) files…"
            let plan = try await ask(agent, model: model, effort: effort, about: group, settings: settings)
            try Task.checkCancellation()
            accept(plan, for: group)
            save()
        }
        if let problem { throw problem }
    }

    private func ask(_ installed: InstalledAgent, model: AgentModel, effort: String?, about files: [WaitingFile], settings: Settings) async throws -> Plan {
        // Copying can take a moment, so keep it off the main thread.
        let workspace = try await Task.detached { try await Workspace(files: files, topics: settings.topics, settings: settings) }.value
        defer { workspace.remove() }
        let result = try await Command(tool: installed.tool, arguments: installed.agent.arguments(model: model, effort: effort, workspace: workspace),
                                       input: workspace.request, folder: workspace.folder, timeLimit: max(10, settings.timeLimit.seconds)).run()
        try Task.checkCancellation()
        return try installed.agent.plan(from: result, workspace: workspace)
    }

    /// Checks the agent's answer. Sure moves happen now if you've allowed it; the rest wait for you.
    private func accept(_ plan: Plan, for files: [WaitingFile]) {
        var batch = Batch(date: .now), answered = Set<Int>()
        refreshTopics()
        for move in plan.moves {
            guard files.indices.contains(move.id), answered.insert(move.id).inserted else { continue }
            let file = files[move.id].url
            guard let topic = Policy.topic(move.topic, existing: topics.map(\.name)) else { answered.remove(move.id); continue }
            let suggestion = Suggestion(file: file, topic: topic,
                                        name: Policy.fileName(move.name, for: file.lastPathComponent, renames: settings.renames),
                                        reason: move.reason, confidence: min(100, max(0, move.confidence)))
            if settings.asksFirst || suggestion.confidence < settings.confidence {
                suggestions.append(suggestion)
            } else {
                self.move(suggestion, in: &batch)
            }
        }
        // Don't ask about the same unanswered file every day.
        for id in files.indices where !answered.contains(id) { skipped.insert(files[id].url.path) }
        finish(batch)
    }

    // MARK: Your decisions

    func accept(_ chosen: [Suggestion]) {
        var batch = Batch(date: .now)
        message = nil
        finishNaming()
        let ids = Set(chosen.map(\.id))
        for suggestion in suggestions where ids.contains(suggestion.id) { move(suggestion, in: &batch) }
        finish(batch)
    }

    func dismiss(_ chosen: [Suggestion]) {
        let ids = Set(chosen.map(\.id))
        skipped.formUnion(chosen.map(\.file.path))
        suggestions.removeAll { ids.contains($0.id) }
        save()
    }

    func change(_ suggestion: Suggestion, to topic: String) {
        guard let index = suggestions.firstIndex(where: { $0.id == suggestion.id }) else { return }
        suggestions[index].topic = topic
        save()
    }

    /// Topics to offer for a file: your folders, and new ones suggested for files still waiting.
    var topicChoices: [String] {
        Set(topics.map(\.name) + suggestions.map(\.topic)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func startNaming(_ suggestion: Suggestion) {
        finishNaming()
        (naming, namingText) = (suggestion.id, "")
    }

    /// Uses the name typed, if there is one. The folder is made when the file moves.
    func finishNaming() {
        if let suggestion = suggestions.first(where: { $0.id == naming }), let topic = Policy.topic(namingText, existing: topicChoices) {
            change(suggestion, to: topic)
        }
        cancelNaming()
    }

    func cancelNaming() { (naming, namingText) = (nil, "") }

    func undo() {
        guard let batch = history.popLast() else { return }
        message = nil
        do {
            let restored = try Filer.undo(batch)
            skipped.formUnion(restored.map(\.path))
            if restored.count < batch.moves.count { message = "Some files had already been moved or deleted, so they weren't put back." }
        } catch {
            history.append(batch) // what's left can be tried again
            message = "Couldn't put everything back: \(error.localizedDescription)"
        }
        refreshTopics()
        save()
    }

    private func move(_ suggestion: Suggestion, in batch: inout Batch) {
        do {
            try Filer.move(suggestion, into: settings.topics, batch: &batch)
            skipped.remove(suggestion.file.path)
            suggestions.removeAll { $0.id == suggestion.id }
        } catch {
            message = error.localizedDescription
            if case Filer.Failure.gone = error { suggestions.removeAll { $0.id == suggestion.id } }
        }
    }

    private func finish(_ batch: Batch) {
        if !batch.moves.isEmpty { history = (history + [batch]).suffix(50) }
        refreshTopics()
        save()
    }

    // MARK: Topics and folders

    func refreshTopics() {
        let found = Filer.topics(in: settings.topics)
        if topics != found { topics = found }
    }

    /// The topics to list in the window, searched and sorted.
    var listedTopics: [Topic] {
        let search = topicSearch.trimmingCharacters(in: .whitespaces)
        return topics.filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.about.localizedStandardContains(search) }
            .sorted(using: topicOrder)
    }

    func showInFinder(_ names: Set<Topic.ID>) {
        NSWorkspace.shared.activateFileViewerSelecting(names.map { settings.topics.appendingPathComponent($0) })
    }

    func addTopic() {
        guard let name = Policy.topic(newTopicName, existing: topics.map(\.name)) else { return }
        let about = newTopicAbout.isEmpty ? topics.first { $0.name == name }?.about ?? "" : newTopicAbout
        describe(Topic(name: name, about: about))
        (newTopicName, newTopicAbout) = ("", "")
    }

    func describe(_ topic: Topic) {
        do { try Filer.save(topic, in: settings.topics) } catch { message = "Couldn't save the topic: \(error.localizedDescription)" }
        refreshTopics()
    }

    func saveDrafts() {
        guard !drafts.isEmpty else { return }
        let changed = topics.filter { drafts[$0.name] != nil && drafts[$0.name] != $0.about }.map { Topic(name: $0.name, about: drafts[$0.name]!) }
        drafts = [:]
        for topic in changed { describe(topic) }
    }

    func addSource(_ folder: URL) {
        guard !settings.sources.contains(where: { $0.standardizedFileURL.path == folder.standardizedFileURL.path }) else { return }
        guard !Self.contains(settings.topics, folder) else {
            message = "\(folder.lastPathComponent) is inside your topics folder, so sorting it would go round in circles."
            return
        }
        message = nil
        settings.sources.append(folder)
    }

    func removeSource(_ folder: URL) { settings.sources.removeAll { $0 == folder } }

    func setTopicsFolder(_ folder: URL) {
        if let source = settings.sources.first(where: { Self.contains(folder, $0) }) {
            message = "That folder contains \(source.lastPathComponent), which Assort sorts. Choose another."
            return
        }
        message = nil
        settings.topics = folder
    }

    /// Whether `inner` is `outer`, or somewhere inside it.
    private static func contains(_ outer: URL, _ inner: URL) -> Bool {
        (inner.standardizedFileURL.path + "/").hasPrefix(outer.standardizedFileURL.path + "/")
    }

    // MARK: Settings

    private var stateFile: URL { support.appendingPathComponent("state.json") }

    private func save() {
        skipped = skipped.filter { FileManager.default.fileExists(atPath: $0) }
        do {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try JSONEncoder().encode(Saved(suggestions: suggestions, history: history, skipped: skipped)).write(to: stateFile, options: .atomic)
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }

    /// Re-reads what can change outside the app; called whenever the panel opens.
    func refresh() {
        opensAtLogin = SMAppService.mainApp.status == .enabled
        refreshTopics()
        if !isWorking { suggestions.removeAll { !FileManager.default.fileExists(atPath: $0.file.path) } }
        Task { await findAgents() }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Couldn't change the login item: \(error.localizedDescription)"
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
