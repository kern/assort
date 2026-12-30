import SwiftUI

struct PanelView: View {
    @ObservedObject var model: AssortModel
    /// Shows a folder chooser with a prompt and a starting folder.
    let chooseFolder: (String, URL, @escaping (URL) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.page {
            case .main: main
            case .topics: page("Topics") { topics }
            case .settings: page("Settings") { settings }
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    @ViewBuilder private var main: some View {
        row("Sort files automatically", detail: status,
            isOn: Binding(get: { model.settings.isOn }, set: { _ in model.toggle() }))
            .font(.headline).disabled(model.agents.isEmpty)

        problem

        Divider()

        if !model.suggestions.isEmpty {
            review
            Divider()
        }

        sortNow

        Divider()

        line("Model") { modelMenu }
        link("Topics", detail: "\(model.topics.count)", to: .topics)
        link("Settings", to: .settings)

        Divider()

        HStack {
            Text("Click the folder to switch. Right-click for this panel.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }

    @ViewBuilder private func page<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Button { model.page = .main } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").foregroundStyle(.secondary)
                Text(title).font(.headline)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Back from \(title)")
        problem
        Divider()
        content()
    }

    @ViewBuilder private var problem: some View {
        if let message = model.message {
            Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var status: String {
        if model.agents.isEmpty { return "Install Claude Code or Codex to start" }
        guard model.settings.isOn else { return "Off, files stay where they are" }
        if model.isWorking { return "Working now" }
        return "Next run \(model.nextRun.formatted(.relative(presentation: .named)))"
    }

    // MARK: Review

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.suggestions.count == 1 ? "1 file to review" : "\(model.suggestions.count) files to review").font(.headline)
            list(model.suggestions, showing: 3, height: 230) { suggestion in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion.file.lastPathComponent).lineLimit(1).truncationMode(.middle).help(suggestion.file.path)
                        if suggestion.name != suggestion.file.lastPathComponent {
                            caption("Rename to \(suggestion.name)")
                        }
                        Menu("\(suggestion.topic)\(model.topics.contains { $0.name == suggestion.topic } ? "" : " (new)")") {
                            ForEach(model.topics) { topic in Button(topic.name) { model.change(suggestion, to: topic.name) } }
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        caption(suggestion.reason)
                    }
                    Spacer(minLength: 0)
                    Button { model.dismiss([suggestion]) } label: { Image(systemName: "xmark") }.help("Leave it where it is")
                    Button { model.accept([suggestion]) } label: { Image(systemName: "checkmark") }.help("Move it")
                }
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([suggestion.file]) }
                }
            }
            HStack {
                Button("Move All") { model.accept(model.suggestions) }
                Button("Dismiss All") { model.dismiss(model.suggestions) }
            }
            .controlSize(.small)
        }
    }

    // MARK: Sort now

    private var sortNow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let activity = model.activity {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(activity)
                    Spacer()
                    Button("Stop", action: model.cancel).controlSize(.small)
                }
            } else {
                HStack(spacing: 6) {
                    Button("Sort Now") { model.sortNow() }.disabled(model.agents.isEmpty)
                    Spacer()
                    Text("older than").foregroundStyle(.secondary)
                    span($model.settings.manualAge, minimum: 0)
                }
            }
            if let last = model.history.last {
                HStack {
                    caption("Moved \(last.moves.count == 1 ? "1 file" : "\(last.moves.count) files") \(last.date.formatted(.relative(presentation: .named)))")
                    Spacer()
                    Button("Undo", action: model.undo).controlSize(.small).disabled(model.isWorking)
                }
            }
        }
    }

    // MARK: Model

    private var modelMenu: some View {
        Menu(model.model.map(\.name) ?? (model.agents.isEmpty ? "None installed" : "Loading…")) {
            ForEach(model.agents) { agent in
                Section(agent.id) {
                    if let problem = agent.problem { Text(problem) }
                    ForEach(agent.models.filter { !$0.isOlder }) { choice($0, from: agent) }
                    if agent.models.contains(where: \.isOlder) {
                        Menu("Older Models") { ForEach(agent.models.filter(\.isOlder)) { choice($0, from: agent) } }
                    }
                }
            }
        }
        .fixedSize().disabled(model.agents.isEmpty)
    }

    private func choice(_ choice: AgentModel, from agent: InstalledAgent) -> some View {
        Toggle(choice.name, isOn: Binding(get: { model.agent?.id == agent.id && model.model?.id == choice.id },
                                          set: { _ in model.choose(choice, from: agent) }))
    }

    // MARK: Topics

    private var topics: some View {
        VStack(alignment: .leading, spacing: 8) {
            caption("Describe a topic to say what belongs there. The agent follows it.")
            if !model.topics.isEmpty {
                list(model.topics, showing: 7, height: 340) { topic in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(topic.name)
                        TextField("What belongs here", text: Binding(get: { model.drafts[topic.name] ?? topic.about }, set: { model.drafts[topic.name] = $0 }))
                            .font(.callout).onSubmit(model.saveDrafts)
                    }
                }
                Divider()
            }
            TextField("New topic, such as 2026 Taxes", text: $model.newTopicName)
            HStack {
                TextField("What belongs there (optional)", text: $model.newTopicAbout).onSubmit(model.addTopic)
                Button("Add", action: model.addTopic).disabled(model.newTopicName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Folders to sort")
                ForEach(model.settings.sources, id: \.self) { source in
                    folder(source) {
                        Button { model.removeSource(source) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Stop sorting this folder")
                    }
                }
                Button("Add Folder…") { chooseFolder("Choose a folder for Assort to sort.", FileManager.default.homeDirectoryForCurrentUser, model.addSource) }
                    .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Keep topics in")
                folder(model.settings.topics) {
                    Button("Change…") { chooseFolder("Choose where to keep topic folders.", model.settings.topics.deletingLastPathComponent(), model.setTopicsFolder) }
                        .controlSize(.small)
                }
            }

            Divider()
            line("Run every") { span($model.settings.interval, minimum: 1) }
            line("Sort files older than") { span($model.settings.age, minimum: 0) }
            row("Ask before moving", isOn: $model.settings.asksFirst)
            row("Rename files with unclear names", isOn: $model.settings.renames)

            Divider()
            if let model = model.model, !model.efforts.isEmpty {
                line("Effort") {
                    Picker("Effort", selection: Binding(get: { self.model.effort ?? "" }, set: { self.model.settings.effort = $0 })) {
                        ForEach(model.efforts, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            number("Always ask below", $model.settings.confidence, in: 0...100, unit: "% sure")
            number("Files per request", $model.settings.filesPerRequest, in: 1...200)
            number("Examples per topic", $model.settings.examplesPerTopic, in: 0...200)
            number("Largest file to open", $model.settings.largestFileMB, in: 0...1_000, unit: "MB")
            line("Time limit") { span($model.settings.timeLimit, minimum: 1) }

            Divider()
            row("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
        }
    }

    // MARK: Pieces

    private func folder<Buttons: View>(_ url: URL, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack {
            Button { NSWorkspace.shared.open(url) } label: {
                Text((url.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.link).help("Open in Finder")
            Spacer()
            buttons()
        }
    }

    private func span(_ span: Binding<Span>, minimum: Int) -> some View {
        HStack(spacing: 4) {
            field(span.amount, in: minimum...9_999)
            Picker("Unit", selection: span.unit) {
                ForEach(Span.Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private func number(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>, unit: String = "") -> some View {
        line(title) {
            HStack(spacing: 4) {
                field(value, in: range)
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
            }
        }
    }

    private func field(_ value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        TextField("", value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }), format: .number)
            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 44)
    }

    /// Scrolls once there's too much to show.
    @ViewBuilder private func list<Item: Identifiable, Row: View>(_ items: [Item], showing count: Int, height: CGFloat, @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        let rows = VStack(alignment: .leading, spacing: 10) { ForEach(items) { row($0) } }
        if items.count > count { ScrollView { rows.padding(.trailing, 12) }.frame(height: height) } else { rows }
    }

    private func line<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            content()
        }
    }

    private func link(_ title: String, detail: String = "", to page: AssortModel.Page) -> some View {
        Button { model.page = page } label: {
            line(title) {
                Text(detail).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { caption(detail) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}
