import SwiftUI

struct PanelView: View {
    @ObservedObject var model: AssortModel
    /// Opens the window on one of its tabs.
    let openWindow: (AssortModel.Page) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Sort files automatically", detail: status,
                isOn: Binding(get: { model.settings.isOn }, set: { _ in model.toggle() }))
                .font(.headline).disabled(model.agents.isEmpty)

            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            if !model.suggestions.isEmpty {
                review
                Divider()
            }

            sortNow

            Divider()

            line("Model") { ModelMenu(model: model) }
            HStack {
                Button("Topics…") { openWindow(.topics) }
                Button("Settings…") { openWindow(.settings) }
            }

            Divider()

            HStack {
                Text("Click the folder to switch. Right-click for this panel.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 360)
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
            HStack {
                Text(model.suggestions.count == 1 ? "1 file to review" : "\(model.suggestions.count) files to review").font(.headline)
                Spacer()
                Button("Dismiss All") { model.dismiss(model.suggestions) }
                Button("Move All") { model.accept(model.suggestions) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.small)

            // Scrolls once there's too much to show.
            let cards = LazyVStack(spacing: 8) { ForEach(model.suggestions) { ReviewCard(model: model, suggestion: $0) } }
            if model.suggestions.count > 4 { ScrollView { cards }.frame(height: 415) } else { cards }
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
                    SpanField(span: $model.settings.manualAge, minimum: 0)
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

    // MARK: Pieces

    private func line<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
            Spacer()
            content()
        }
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

// MARK: - Shared with the window

/// The models each installed agent offers.
struct ModelMenu: View {
    @ObservedObject var model: AssortModel

    var body: some View {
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
}

struct SpanField: View {
    @Binding var span: Span
    let minimum: Int

    var body: some View {
        HStack(spacing: 4) {
            NumberField(value: $span.amount, range: minimum...9_999)
            Picker("Unit", selection: $span.unit) {
                ForEach(Span.Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }
}

struct NumberField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }), format: .number)
            .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 52)
    }
}
