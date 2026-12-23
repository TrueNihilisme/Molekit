import Foundation

/// Some caches (npm, pip, uv, Go and so on) are cleaned by the tool's own command. Mole announces
/// them in the preview as "pip cache · would clean", without a path, and they are missing from
/// clean-list.txt. To protect them, Molekit asks each tool for its cache folder, as Mole does.
public enum ToolCaches {
    /// The name in a preview row that has no path in clean-list.txt, or nil for ordinary rows.
    /// "○ uv cache · would clean" → "uv cache"
    public static func announced(in line: String) -> String? {
        let row = line.trimmingCharacters(in: .whitespaces)
        guard row.hasPrefix("○"), !row.contains("would skip"),
              let m = Rx.match(#"^○\s*(?:(Homebrew cleanup)\s*·|(.+?)(?:\s*·|,)\s*would\s+(?!clean 0B))"#, row) else { return nil }
        return m[1] ?? m[2]
    }

    struct Tool {
        let row: String
        let folders: [String]
        var command: [String] = []
    }

    static let tools: [Tool] = [
        Tool(row: "npm cache", folders: ["~/.npm"], command: ["npm", "config", "get", "cache"]),
        Tool(row: "pnpm cache", folders: ["~/Library/pnpm/store"], command: ["pnpm", "store", "path"]),
        Tool(row: "bun cache", folders: ["~/.bun/install/cache"], command: ["bun", "pm", "cache"]),
        Tool(row: "Corepack cache", folders: ["~/.cache/node/corepack"]),
        Tool(row: "pip cache", folders: ["~/Library/Caches/pip"], command: ["pip3", "cache", "dir"]),
        Tool(row: "uv cache", folders: ["~/.cache/uv"], command: ["uv", "cache", "dir"]),
        Tool(row: "Go module cache", folders: ["~/go/pkg/mod"], command: ["go", "env", "GOMODCACHE"]),
        Tool(row: "Go build cache", folders: ["~/Library/Caches/go-build"], command: ["go", "env", "GOCACHE"]),
        Tool(row: "mise cache", folders: ["~/Library/Caches/mise"], command: ["mise", "cache", "path"]),
        Tool(row: "GitHub CLI cache", folders: ["~/.cache/gh"]),
        Tool(row: "Homebrew", folders: ["~/Library/Caches/Homebrew"]),
        Tool(row: "conda", folders: ["~/.conda/pkgs", "~/anaconda3/pkgs", "~/miniconda3/pkgs", "~/miniforge3/pkgs", "~/mambaforge/pkgs"]),
        Tool(row: "Nix store", folders: ["/nix/store"]),
        Tool(row: "Trash", folders: ["~/.Trash"])
    ]

    /// Folders to protect for the announced rows. Rows Molekit does not know give nothing;
    /// the caller checks with a second preview that nothing unticked is left.
    public static func folders(for rows: Set<String>, home: String = NSHomeDirectory()) async -> [String] {
        let wanted = tools.filter { tool in rows.contains { $0.hasPrefix(tool.row) } }
        return await withTaskGroup(of: [String].self) { group in
            for tool in wanted {
                group.addTask {
                    var found = tool.folders.map { $0.hasPrefix("~") ? home + $0.dropFirst() : $0 }
                    if !tool.command.isEmpty, let path = await firstPath(tool.command) { found.append(path) }
                    return found
                }
            }
            var all: [String] = []
            for await found in group { for path in found where !all.contains(path) { all.append(path) } }
            return all
        }
    }

    /// Runs one short command and returns the absolute path it prints.
    private static func firstPath(_ command: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = command
                process.environment = MoleCLI.environment()
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                process.standardInput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                let pipe = Pipe()
                process.standardOutput = pipe
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { process.terminate() } }
                let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                let path = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("/") }
                continuation.resume(returning: process.terminationStatus == 0 ? path : nil)
            }
        }
    }
}
