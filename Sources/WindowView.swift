import SwiftUI

/// The window, for things that need more room than the panel.
struct WindowView: View {
    @ObservedObject var model: AssortModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $model.page) {
                Text("Topics").tag(AssortModel.Page.topics)
                Text("Settings").tag(AssortModel.Page.settings)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(12)

            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding([.horizontal, .bottom], 12)
            }

            switch model.page {
            case .topics: topics
            case .settings: settings
            }
        }
        .frame(minWidth: 560, minHeight: 400)
    }

    // MARK: Topics

    private var topics: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Describe a topic to say what belongs there. The agent follows it.").foregroundStyle(.secondary)
                Spacer()
                TextField("Search", text: $model.topicSearch).frame(width: 160)
            }
            .padding([.horizontal, .bottom], 12)

            Table(model.listedTopics, selection: $model.selectedTopics, sortOrder: $model.topicOrder) {
                TableColumn("Topic", value: \.name).width(min: 100, ideal: 170)
                TableColumn("What belongs here", value: \.about) { topic in
                    TextField("Decided from what's in it", text: Binding(get: { model.drafts[topic.name] ?? topic.about }, set: { model.drafts[topic.name] = $0 }))
                        .textFieldStyle(.plain).onSubmit(model.saveDrafts).help(topic.about)
                }
                .width(min: 200, ideal: 420)
                TableColumn("Files", value: \.count) { Text("\($0.count)").monospacedDigit().foregroundStyle(.secondary) }.width(50)
            }
            .contextMenu(forSelectionType: Topic.ID.self) { names in
                Button("Show in Finder") { model.showInFinder(names) }.disabled(names.isEmpty)
            } primaryAction: { model.showInFinder($0) }

            Divider()

            HStack {
                TextField("New topic, such as 2026 Taxes", text: $model.newTopicName).frame(width: 200).onSubmit(model.addTopic)
                TextField("What belongs there (optional)", text: $model.newTopicAbout).onSubmit(model.addTopic)
                Button("Add", action: model.addTopic).disabled(model.newTopicName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .textFieldStyle(.roundedBorder)
    }

    // MARK: Settings

    private var settings: some View {
        Form {
            Section("Folders to sort") {
                ForEach(model.settings.sources, id: \.self) { source in
                    folder(source) {
                        Button("Remove") { model.removeSource(source) }
                    }
                }
                Button("Add Folder…") { choose("Choose a folder for Assort to sort.", from: FileManager.default.homeDirectoryForCurrentUser, then: model.addSource) }
            }
            Section("Keep topics in") {
                folder(model.settings.topics) {
                    Button("Change…") { choose("Choose where to keep topic folders.", from: model.settings.topics.deletingLastPathComponent(), then: model.setTopicsFolder) }
                }
            }
            Section("Automatic sorting") {
                LabeledContent("Run every") { SpanField(span: $model.settings.interval, minimum: 1) }
                LabeledContent("Sort files older than") { SpanField(span: $model.settings.age, minimum: 0) }
                Toggle("Ask before moving", isOn: $model.settings.asksFirst)
                number("Always ask below", $model.settings.confidence, in: 0...100, unit: "% sure").disabled(model.settings.asksFirst)
                Toggle("Rename files with unclear names", isOn: $model.settings.renames)
            }
            Section("Agent") {
                LabeledContent("Model") { ModelMenu(model: model) }
                if let efforts = model.model?.efforts, !efforts.isEmpty {
                    Picker("Effort", selection: Binding(get: { model.effort ?? "" }, set: { model.settings.effort = $0 })) {
                        ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                number("Files per request", $model.settings.filesPerRequest, in: 1...200)
                number("Examples per topic", $model.settings.examplesPerTopic, in: 0...200)
                number("Largest file to open", $model.settings.largestFileMB, in: 0...1_000, unit: "MB")
                LabeledContent("Time limit per request") { SpanField(span: $model.settings.timeLimit, minimum: 1) }
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
            }
        }
        .formStyle(.grouped)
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

    private func number(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>, unit: String = "") -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                NumberField(value: value, range: range)
                if !unit.isEmpty { Text(unit) }
            }
        }
    }

    private func choose(_ prompt: String, from start: URL, then use: (URL) -> Void) {
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.message = prompt
        chooser.prompt = "Choose"
        chooser.directoryURL = start
        if chooser.runModal() == .OK, let folder = chooser.url { use(folder) }
    }
}
