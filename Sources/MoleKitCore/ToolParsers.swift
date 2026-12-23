import Foundation

// Previews (`--dry-run`) of the interactive Mole tools, formats of mo 1.71 to 1.78.

/// `mo uninstall --dry-run <app>`: what goes, which personal data goes with it and which stays.
public struct UninstallPreview: Sendable, Equatable {
    public struct File: Sendable, Equatable, Identifiable {
        public let path: String
        public let bytes: Int64?
        public var id: String { path }
    }
    public let remove: [File]
    /// Personal data Mole removes with the app (selected by default since mo 1.76).
    public let removeData: [File]
    public let keep: [String]
    /// Remarks such as "Leftovers kept (scan timed out)".
    public let notes: [String]
    public var totalBytes: Int64 { (remove + removeData).compactMap(\.bytes).reduce(0, +) }
    /// Mole skipped the app, for example because two apps share the name.
    public var isEmpty: Bool { remove.isEmpty && removeData.isEmpty && keep.isEmpty }

    public static func parse(_ stdout: String) -> UninstallPreview {
        enum Part { case none, remove, removeData, keep }
        var part = Part.none
        var remove: [File] = [], removeData: [File] = [], keep: [String] = [], notes: [String] = []
        for raw in stdout.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Files to be removed") { part = .remove; continue }
            if line.hasPrefix("Personal data to remove") { part = .removeData; continue }
            if line.hasPrefix("Personal data") { part = .keep; continue }
            switch part {
            case .remove, .removeData:
                if let file = file(line) {
                    if part == .remove { remove.append(file) } else { removeData.append(file) }
                } else if raw.hasPrefix("  "), let m = Rx.match(#"^◎\s*+(?!Review only:|System:)(.+)$"#, line) {
                    notes.append(m[1] ?? "")
                }
            case .keep:
                if let m = Rx.match(#"^⊙\s*(.+)$"#, line) { keep.append(m[1] ?? "") }
            case .none: break
            }
        }
        return UninstallPreview(remove: remove, removeData: removeData, keep: keep, notes: notes)
    }

    /// "✓ /path · 166.1MB" (mo 1.77+), "✓ /path , 166.1MB" (older) or "✓ /path" without a size.
    private static func file(_ line: String) -> File? {
        if let m = Rx.match(#"^✓\s*(\S.*?)\s*[,·]\s*([0-9.]+\s*(?:B|KB|MB|GB|TB))$"#, line) {
            return File(path: m[1] ?? "", bytes: ByteSize.parse(m[2] ?? ""))
        }
        return Rx.match(#"^✓\s*(/.+|~/.+)$"#, line).map { File(path: $0[1] ?? "", bytes: nil) }
    }
}

/// Arguments for `mo uninstall`, depending on what the installed Mole understands.
public enum UninstallCommand {
    /// `--keep-data` exists since mo 1.76.
    public static func canKeepData(version: String?) -> Bool { atLeast("1.76.0", version) }
    /// An app path instead of a name since mo 1.78. It tells two apps with one name apart.
    public static func acceptsPath(version: String?) -> Bool { atLeast("1.78.0", version) }

    public static func arguments(for app: InstalledApp, keepData: Bool, version: String?, dryRun: Bool) -> [String] {
        var args = ["uninstall"]
        if dryRun { args.append("--dry-run") }
        if keepData, canKeepData(version: version) { args.append("--keep-data") }
        if let path = app.path, path.hasPrefix("/"), acceptsPath(version: version) {
            args.append(path)
        } else {
            args.append(app.uninstallName ?? app.name)
        }
        return args
    }

    private static func atLeast(_ needed: String, _ version: String?) -> Bool {
        guard let version else { return false }
        return !MoleUpdate.isNewer(needed, than: version)
    }
}

/// `mo slim --dry-run`: apps and how much Intel code each carries.
public struct SlimPreview: Sendable, Equatable {
    public struct App: Sendable, Equatable, Identifiable {
        public let name: String
        public let bytes: Int64
        public var id: String { name }
    }
    public let apps: [App]
    public let reportedTotal: Int64?
    public var total: Int64 { reportedTotal ?? apps.reduce(0) { $0 + $1.bytes } }

    public static func parse(_ stdout: String) -> SlimPreview {
        var apps: [App] = []
        var total: Int64?
        for raw in stdout.split(separator: "\n") {
            let line = String(raw)
            if let m = Rx.match(#"^\s*[0-9]+\s+apps?,\s*([0-9.]+\s*(?:B|KB|MB|GB|TB))\s+of Intel code"#, line) {
                total = ByteSize.parse(m[1] ?? "")
            } else if let m = Rx.match(#"^\s{2,}(\S.*?)\s{2,}([0-9.]+\s*(?:B|KB|MB|GB|TB))\s*$"#, line) {
                apps.append(App(name: m[1] ?? "", bytes: ByteSize.parse(m[2] ?? "") ?? 0))
            }
        }
        return SlimPreview(apps: apps, reportedTotal: total)
    }
}

/// `mo optimize --dry-run`: maintenance steps grouped by section.
public struct OptimizePreview: Sendable, Equatable {
    public struct Step: Sendable, Equatable, Identifiable {
        public let section: String
        public let lines: [String]
        /// Mole marks things that need attention with ◎.
        public let needsAttention: Bool
        public var id: String { section }
    }
    public let steps: [Step]

    public static func parse(_ stdout: String) -> OptimizePreview {
        var steps: [Step] = []
        var section: String?
        var lines: [String] = []
        var attention = false
        func close() {
            if let section { steps.append(Step(section: section, lines: lines, needsAttention: attention)) }
            lines = []; attention = false
        }
        for raw in stdout.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("➤") {
                close()
                section = line.dropFirst().trimmingCharacters(in: .whitespaces)
            } else if section != nil, let m = Rx.match(#"^([○◎✓⊙])\s*(.+)$"#, line) {
                if m[1] == "◎" { attention = true }
                lines.append(m[2] ?? "")
            }
        }
        close()
        return OptimizePreview(steps: steps)
    }
}

/// `mo installer --dry-run`: installer files found (or none).
public struct InstallerPreview: Sendable, Equatable {
    /// Mole prints a shortened name and the folder label ("Downloads"), not the full path.
    public struct File: Sendable, Equatable {
        public let name: String
        public let bytes: Int64?
        public let location: String
    }
    public let files: [File]
    public let nothingFound: Bool

    public static func parse(_ stdout: String) -> InstallerPreview {
        var files: [File] = []
        for raw in stdout.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let m = Rx.match(#"^(\S.*?)\s+([0-9.]+\s*(?:B|KB|MB|GB|TB))\s*\|\s*(.+)$"#, line) {
                files.append(File(name: m[1] ?? "", bytes: ByteSize.parse(m[2] ?? ""), location: m[3] ?? ""))
            }
        }
        // The dry-run banner also says "No installer files will be removed"; only this line means none were found.
        return InstallerPreview(files: files, nothingFound: stdout.contains("No installer files to clean"))
    }
}
