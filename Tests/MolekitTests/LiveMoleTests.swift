import XCTest
@testable import MoleKitCore

/// Runs read-only and `--dry-run` commands against the real `mo`.
/// Skipped unless MOLEKIT_LIVE=1, so CI never touches a real Mac.
final class LiveMoleTests: XCTestCase {
    private func cli() throws -> MoleCLI {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MOLEKIT_LIVE"] == "1", "set MOLEKIT_LIVE=1")
        return try XCTUnwrap(MoleCLI.locate(), "mo not installed")
    }

    func testStatus() async throws {
        let out = try await cli().runChecked(["status", "--json"])
        let s = try MoleJSON.decode(StatusSnapshot.self, from: out.stdout)
        XCTAssertNotNil(s.cpu?.usage)
        XCTAssertNotNil(s.rootDisk?.total)
    }

    func testHistory() async throws {
        let out = try await cli().runChecked(["history", "--json", "--limit", "5"])
        _ = try MoleJSON.decode(HistoryResult.self, from: out.stdout)
    }

    func testUninstallList() async throws {
        let out = try await cli().runChecked(["uninstall", "--list"])
        let apps = try MoleJSON.decode([InstalledApp].self, from: out.stdout)
        XCTAssertFalse(apps.isEmpty)
    }

    func testCleanDryRun() async throws {
        let out = try await cli().run(["clean", "--dry-run"])
        XCTAssertEqual(out.status, 0, out.stderr)
        XCTAssertNotNil(SummaryParser.clean(out.stdout), "no summary in: \(out.stdout.suffix(400))")
        let text = try String(contentsOf: CleanListParser.defaultURL, encoding: .utf8)
        XCTAssertFalse(CleanListParser.parse(text).nonEmptySections.isEmpty)
    }

    func testPurgeDryRun() async throws {
        let out = try await cli().run(["purge", "--dry-run"])
        XCTAssertEqual(out.status, 0, out.stderr)
        _ = PurgeParser.parse(out.stdout)
    }

    /// Unticks "Developer tools" the way the app does and asks Mole (dry run) what is left of it.
    func testUntickedToolCachesStay() async throws {
        let cli = try cli()
        let title = "Developer tools"
        func announced() async throws -> [String] {
            var section = "", names: [String] = []
            for try await line in cli.lines(["clean", "--dry-run"]) {
                if line.hasPrefix("➤") { section = line.dropFirst().trimmingCharacters(in: .whitespaces) }
                if section == title, let name = ToolCaches.announced(in: line) { names.append(name) }
            }
            return names
        }
        let before = try await announced()
        try XCTSkipIf(before.isEmpty, "no tool caches on this Mac")
        let text = try String(contentsOf: CleanListParser.defaultURL, encoding: .utf8)
        let paths = CleanListParser.parse(text).sections.filter { $0.title == title }.flatMap { $0.items.map(\.path) }
        let defaults = await cli.defaultWhitelist()
        let session = WhitelistSession()
        try session.apply(paths: paths + (await ToolCaches.folders(for: Set(before))), defaults: try XCTUnwrap(defaults))
        defer { try? session.restore() }
        let after = try await announced()
        XCTAssertEqual(after, [], "still cleaned; before: \(before)")
    }

    /// Stop has to end `mo` itself, not only the reading of its output.
    func testCancelStopsMole() async throws {
        let cli = try cli()
        let task = Task { for try await _ in cli.lines(["clean", "--dry-run"]) {} }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        XCTAssertGreaterThan(Self.cleanProcesses(), 0)
        task.cancel()
        _ = try? await task.value
        for _ in 0..<20 where Self.cleanProcesses() > 0 { try await Task.sleep(nanoseconds: 500_000_000) }
        XCTAssertEqual(Self.cleanProcesses(), 0, "mo is still running 10 s after Stop")
    }

    /// How many `clean.sh --dry-run` processes run on this Mac.
    private static func cleanProcesses() -> Int {
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,command="]
        ps.standardOutput = pipe
        try? ps.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").filter { $0.contains("clean.sh --dry-run") }.count
    }

    func testUninstallPreviewByPath() async throws {
        let cli = try cli()
        let version = await MoleUpdate.installedVersion(cli)
        try XCTSkipUnless(UninstallCommand.acceptsPath(version: version), "needs mo 1.78")
        let list = try await cli.runChecked(["uninstall", "--list"])
        let apps = try MoleJSON.decode([InstalledApp].self, from: list.stdout)
        let app = try XCTUnwrap(apps.first { $0.path?.hasPrefix("/Applications/") == true })
        let out = try await cli.run(UninstallCommand.arguments(for: app, keepData: true, version: version, dryRun: true))
        let p = UninstallPreview.parse(out.stdout)
        XCTAssertEqual(p.remove.first?.path, app.path)
        XCTAssertGreaterThan(p.totalBytes, 0)
        XCTAssertTrue(p.removeData.isEmpty, "--keep-data keeps all personal data")
    }

    func testInstallerDryRun() async throws {
        let p = InstallerPreview.parse(try await cli().run(["installer", "--dry-run"]).stdout)
        XCTAssertEqual(p.files.isEmpty, p.nothingFound)
    }

    func testStatusStream() async throws {
        var count = 0
        for try await line in try cli().lines(["status", "--watch", "--interval", "1s"]) {
            _ = try MoleJSON.decode(StatusSnapshot.self, from: line)
            count += 1
            if count == 2 { break }
        }
        XCTAssertEqual(count, 2)
    }
}
