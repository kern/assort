import Foundation

/// A length of time, as shown in the panel.
struct Span: Codable, Hashable {
    enum Unit: String, Codable, CaseIterable {
        case minutes, hours, days, weeks

        var seconds: Double {
            switch self {
            case .minutes: 60
            case .hours: 3_600
            case .days: 86_400
            case .weeks: 604_800
            }
        }
    }

    var amount: Int
    var unit: Unit

    var seconds: Double { Double(max(0, amount)) * unit.seconds }
    var text: String { amount == 1 ? String(unit.rawValue.dropLast()) : "\(amount) \(unit.rawValue)" }
}

/// Everything you can change in the panel.
struct Settings: Codable, Equatable {
    var isOn = false
    var sources: [URL]
    var topics: URL

    var interval = Span(amount: 24, unit: .hours)
    /// Scheduled runs leave files alone until they've been there this long.
    var age = Span(amount: 24, unit: .hours)
    /// The same, for Sort Now.
    var manualAge = Span(amount: 24, unit: .hours)

    var asksFirst = true
    var renames = true

    /// Nil picks the default for whatever is installed.
    var agent: String?
    var model: String?
    /// Nil picks the lowest the model supports.
    var effort: String?

    /// How sure the agent must be before a file moves without asking, as a percentage.
    var confidence = 70
    var filesPerRequest = 25
    /// How many files from each topic the agent can look at.
    var examplesPerTopic = 15
    /// Larger files are judged by name alone.
    var largestFileMB = 50
    var timeLimit = Span(amount: 5, unit: .minutes)

    static func standard(home: URL, screenshots: String?) -> Settings {
        var sources = [home.appendingPathComponent("Desktop"), home.appendingPathComponent("Downloads")]
        if let screenshots {
            let folder = URL(fileURLWithPath: (screenshots as NSString).expandingTildeInPath)
            if !sources.contains(where: { $0.path == folder.path }) { sources.append(folder) }
        }
        return Settings(sources: sources, topics: home.appendingPathComponent("Documents/Assort"))
    }
}
