import Foundation

/// What Assort will and won't do with a file. Pure rules, so they can be tested without files.
enum Policy {
    // MARK: Which files

    /// Skips hidden files, unfinished downloads, and anything that looks like a key or password.
    static func isSortable(_ name: String) -> Bool {
        let type = (name as NSString).pathExtension.lowercased()
        return !name.hasPrefix(".") && !unfinished.contains(type) && !isSecret(name)
    }

    /// Never shown to an agent, whether waiting or already in a topic.
    static func isSecret(_ name: String) -> Bool {
        let lowercased = name.lowercased(), type = (name as NSString).pathExtension.lowercased()
        return secrets.contains(type) || lowercased.hasPrefix(".env") || lowercased.hasPrefix("id_rsa") || lowercased.hasPrefix("id_ed25519")
    }

    /// Files that coding agents obey, so they're never put in front of one.
    static func isAgentInstructions(_ name: String) -> Bool {
        ["claude.md", "claude.local.md", "agents.md", "agents.override.md"].contains(name.lowercased())
    }

    private static let unfinished: Set = ["download", "crdownload", "part", "partial", "opdownload", "tmp"]
    private static let secrets: Set = ["pem", "key", "p8", "p12", "pfx", "ppk", "asc", "gpg", "kdbx", "keychain",
                                       "keychain-db", "1pux", "1pif", "agilekeychain", "ovpn", "env", "mobileprovision"]

    static func isDue(last: Date?, interval: Double, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval || last > now // the clock was set back
    }

    // MARK: What the agent asked for

    /// Turns a suggested topic into a safe folder name, matching an existing topic if there is one.
    static func topic(_ suggestion: String, existing: [String]) -> String? {
        guard let name = safeName(suggestion, limit: 60) else { return nil }
        return existing.first { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } ?? name
    }

    /// The name a file should have. Good names are kept, and the type never changes.
    static func fileName(_ suggestion: String, for original: String, renames: Bool) -> String {
        guard renames, isPoorName(original) else { return original }
        let type = (original as NSString).pathExtension
        var stem = suggestion
        if !type.isEmpty, (suggestion as NSString).pathExtension.lowercased() == type.lowercased() {
            stem = (suggestion as NSString).deletingPathExtension
        }
        guard let stem = safeName(stem, limit: 100) else { return original }
        return type.isEmpty ? stem : "\(stem).\(type)"
    }

    /// Whether a name says nothing about the file, like "Screenshot 2026-12-29" or "doc_0041".
    static func isPoorName(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        let generic = #"^(screen ?shot|screen recording|cleanshot|img|dsc|pxl|image|photo|video|scan|scanned|document|doc|file|untitled|unnamed|download|new)([\W_\d]|at|am|pm|copy|document|file)*$"#
        let code = #"^[0-9a-f\W_]{8,}$"#
        return [generic, code].contains { stem.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
            || stem.filter(\.isLetter).count < 3
    }

    private static func safeName(_ text: String, limit: Int) -> String? {
        let cleaned = text.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines))
            .joined(separator: " ").split(separator: " ").joined(separator: " ")
        let name = cleaned.drop { $0 == "." || $0 == " " }.prefix(limit).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
