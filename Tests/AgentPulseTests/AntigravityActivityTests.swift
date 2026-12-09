import XCTest
@testable import AgentPulseCore

final class AntigravityActivityTests: XCTestCase {
    func testParsesStoredTimestamps() {
        XCTAssertEqual(
            AntigravityActivity.parseTimestamp("2026-12-09 02:37:36.974942+00:00")?.timeIntervalSince1970 ?? 0,
            Date(timeIntervalSince1970: 1_796_783_856.974).timeIntervalSince1970,
            accuracy: 0.01
        )
        XCTAssertNotNil(AntigravityActivity.parseTimestamp("2026-12-09 02:37:36+00:00"))
        XCTAssertNotNil(AntigravityActivity.parseTimestamp("2026-12-09 02:37:36"))
        XCTAssertNil(AntigravityActivity.parseTimestamp(""))
    }

    func testWorkspacePath() {
        XCTAssertEqual(AntigravityActivity.workspacePath(#"["file:///Users/me/orca","file:///x"]"#), "/Users/me/orca")
        XCTAssertNil(AntigravityActivity.workspacePath("[]"))
        XCTAssertNil(AntigravityActivity.workspacePath("not json"))
    }

    func testSummary() {
        XCTAssertEqual(
            AntigravityActivity.summarize(title: "Mac アプリ開発", preview: "x", running: true, fromCLI: false),
            "実行中 · Mac アプリ開発"
        )
        XCTAssertEqual(
            AntigravityActivity.summarize(title: "", preview: "数字だけで: 12*12", running: false, fromCLI: true),
            "待機中 · CLI · 数字だけで: 12*12"
        )
    }

    func testDetectsTheCLIProcess() {
        XCTAssertEqual(ProcessScanner.classify(command: "/Users/x/.local/bin/agy -p hello"), .antigravity)
        XCTAssertEqual(ProcessScanner.classify(command: "agy"), .antigravity)
        XCTAssertNil(ProcessScanner.classify(command: "/usr/bin/agyle"))
    }

    func testRunningSessionsStayWorkingWhileQuiet() {
        let now = Date()
        let quietRunning = AgentSession(id: "a", tool: .antigravity, lastUpdate: now - 900, summary: "", reportsRunning: true)
        let staleRunning = AgentSession(id: "b", tool: .antigravity, lastUpdate: now - 4_000, summary: "", reportsRunning: true)
        let quietIdle = AgentSession(id: "c", tool: .antigravity, lastUpdate: now - 900, summary: "")
        XCTAssertTrue(quietRunning.isWorking(now: now))
        XCTAssertFalse(staleRunning.isWorking(now: now))
        XCTAssertFalse(quietIdle.isWorking(now: now))
    }

    func testCollectReadsTheConversationIndex() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "agy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appending(path: "conversation_summaries.db").path

        let now = Date()
        func stamp(_ secondsAgo: TimeInterval) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSS"
            return formatter.string(from: now - secondsAgo) + "+00:00"
        }
        let sql = """
        CREATE TABLE conversation_summaries (conversation_id text, title text, preview text, last_modified_time datetime,
          workspace_uris text, status text, source text, killed numeric);
        INSERT INTO conversation_summaries VALUES
          ('recent', '', 'hello', '\(stamp(20))', '["file:///Users/me/a"]', 'CASCADE_RUN_STATUS_IDLE', 'CORTEX_TRAJECTORY_SOURCE_CLI', 0),
          ('long-run', 'Build app', '', '\(stamp(1_200))', '["file:///Users/me/b"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0),
          ('old-idle', 'Old', '', '\(stamp(1_200))', '[]', 'CASCADE_RUN_STATUS_IDLE', '', 0),
          ('stale-run', 'Crashed', '', '\(stamp(7_200))', '[]', 'CASCADE_RUN_STATUS_RUNNING', '', 0),
          ('killed', 'Killed', '', '\(stamp(1_200))', '[]', 'CASCADE_RUN_STATUS_RUNNING', '', 1);
        """
        let result = Shell.run("/usr/bin/sqlite3", [path, sql], timeout: 10)
        XCTAssertTrue(result.succeeded, result.stderr)

        let sessions = AntigravityActivity.collect(within: 600, databasePath: path, now: now)
        XCTAssertEqual(Set(sessions.map(\.id)), ["agy:recent", "agy:long-run"])
        let longRun = try XCTUnwrap(sessions.first { $0.id == "agy:long-run" })
        XCTAssertTrue(longRun.reportsRunning)
        XCTAssertEqual(longRun.cwd, "/Users/me/b")
        XCTAssertEqual(longRun.summary, "実行中 · Build app")
        XCTAssertEqual(sessions.first { $0.id == "agy:recent" }?.summary, "待機中 · CLI · hello")
    }
}
