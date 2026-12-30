import QuickLookThumbnailing
import SwiftUI

/// One file waiting for a decision: what it is, where it would go, and why.
struct ReviewCard: View {
    @ObservedObject var model: AssortModel
    let suggestion: Suggestion
    @FocusState private var isNaming: Bool

    private var isNew: Bool { !model.topics.contains { $0.name == suggestion.topic } }
    private var original: String { suggestion.file.lastPathComponent }

    var body: some View {
        HStack(spacing: 12) {
            Button { NSWorkspace.shared.open(suggestion.file) } label: { Thumbnail(file: suggestion.file) }
                .buttonStyle(.plain).help("Open \(original)").accessibilityLabel("Open \(original)")

            VStack(alignment: .leading, spacing: 0) {
                Text(suggestion.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(suggestion.name)
                if suggestion.name != original {
                    Text("was \(original)").font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle).help(original)
                }
                topic.padding(.vertical, 5)
                Text(suggestion.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(suggestion.reason)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                decision("xmark", "Leave it where it is", color: .secondary) { model.dismiss([suggestion]) }
                decision("checkmark", "Move to \(suggestion.topic)", color: .green) { model.accept([suggestion]) }
            }
        }
        .padding(10)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(suggestion.file) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([suggestion.file]) }
        }
    }

    @ViewBuilder private var topic: some View {
        if model.naming == suggestion.id { newTopic } else { tag }
    }

    private var newTopic: some View {
        HStack(spacing: 6) {
            TextField("Name the topic", text: $model.namingText)
                .textFieldStyle(.roundedBorder).controlSize(.small).focused($isNaming)
                .onSubmit(model.finishNaming).onExitCommand(perform: model.cancelNaming)
                .onAppear { isNaming = true }
            Button("Done", action: model.finishNaming).controlSize(.small)
        }
    }

    private var tag: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: isNew ? "folder.badge.plus" : "folder.fill")
                Text(suggestion.topic).lineLimit(1)
                Image(systemName: "chevron.down").imageScale(.small).opacity(0.6)
            }
            .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.13), in: Capsule())
            .accessibilityHidden(true)
            .layoutPriority(1)
            .overlay {
                PopUpMenu(label: "Topic: \(suggestion.topic)", choices: { model.topicChoices }, chosen: suggestion.topic,
                          choose: { model.change(suggestion, to: $0) }, create: { model.startNaming(suggestion) })
            }
            .help(isNew ? "Makes a new topic. Click to choose another." : "Click to choose another topic")

            if isNew { Text("New").fixedSize().font(.caption).foregroundStyle(.secondary) }
            if suggestion.confidence < model.settings.confidence {
                Text("Not sure").fixedSize().font(.caption).foregroundStyle(.orange).help("The agent is \(suggestion.confidence)% sure")
            }
        }
    }

    private func decision(_ symbol: String, _ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(color.opacity(0.15), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

/// Opens a native menu from anywhere on the tag, even if the click is also the one that activates the panel.
struct PopUpMenu: NSViewRepresentable {
    let label: String
    let choices: () -> [String]
    let chosen: String
    let choose: (String) -> Void
    let create: () -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.content = self }

    final class Anchor: NSView {
        var content: PopUpMenu?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { open() }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }
        override func accessibilityLabel() -> String? { content?.label }
        override func accessibilityPerformPress() -> Bool { open(); return true }

        private func open() {
            guard let content else { return }
            let menu = NSMenu()
            menu.addItem(withTitle: "New Topic…", action: #selector(create), keyEquivalent: "").target = self
            menu.addItem(.separator())
            for choice in content.choices() {
                let item = menu.addItem(withTitle: choice, action: #selector(pick), keyEquivalent: "")
                item.target = self
                item.state = choice == content.chosen ? .on : .off
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY + 4 : -4), in: self)
        }

        @objc private func create() { content?.create() }
        @objc private func pick(_ item: NSMenuItem) { content?.choose(item.title) }
    }
}

/// A small picture of the file's contents, or its icon if it has none.
private struct Thumbnail: View {
    let file: URL
    @StateObject private var loader = Loader()

    @MainActor private final class Loader: ObservableObject {
        @Published var image: NSImage?

        func load(_ file: URL) async {
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 120, height: 120), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }

    var body: some View {
        // Every preview is the same square, whatever the file's shape. Pages show their top, where the title is.
        RoundedRectangle(cornerRadius: 8).fill(loader.image == nil ? Color.primary.opacity(0.05) : .white)
            .overlay(alignment: .top) {
                if let image = loader.image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                }
            }
            .overlay {
                if loader.image == nil {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().scaledToFit().padding(10)
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1)))
            .contentShape(Rectangle())
            .task(id: file) { await loader.load(file) }
    }
}
