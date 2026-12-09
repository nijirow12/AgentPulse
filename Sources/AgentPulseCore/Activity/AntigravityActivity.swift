import Foundation

/// Antigravity (`agy` CLI and the Antigravity app) activity, from the conversation index it keeps
/// in `~/.gemini/antigravity/conversation_summaries.db`. Opened read-only.
public enum AntigravityActivity {
    public static var defaultDatabasePath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".gemini/antigravity/conversation_summaries.db").path
    }

    /// Antigravity says itself when a conversation is running, so a running one counts as working
    /// even while quiet (a long command, an approval prompt) — up to this long after its last change,
    /// in case a crash left the status behind.
    public static let runningGrace: TimeInterval = 3_600

    public static func collect(
        within window: TimeInterval = 600,
        databasePath: String = defaultDatabasePath,
        now: Date = Date()
    ) -> [AgentSession] {
        guard let db = SQLiteReader(path: databasePath) else { return [] }
        let since = timestampFormatter.string(from: now.addingTimeInterval(-max(window, runningGrace)))
        guard let rows = db.query(
            """
            SELECT conversation_id, title, preview, last_modified_time, workspace_uris, status, source, killed
            FROM conversation_summaries
            WHERE last_modified_time > ?
            ORDER BY last_modified_time DESC
            """,
            [.text(since)]
        ) else { return [] }

        return rows.compactMap { row -> AgentSession? in
            guard
                let id = row["conversation_id"]?.stringValue,
                let updated = parseTimestamp(row["last_modified_time"]?.stringValue)
            else { return nil }
            let running = row["status"]?.stringValue == "CASCADE_RUN_STATUS_RUNNING"
                && (row["killed"]?.intValue ?? 0) == 0
            let age = now.timeIntervalSince(updated)
            guard age <= window || (running && age <= runningGrace) else { return nil }

            return AgentSession(
                id: "agy:\(id)",
                tool: .antigravity,
                cwd: workspacePath(row["workspace_uris"]?.stringValue),
                lastUpdate: updated,
                summary: summarize(
                    title: row["title"]?.stringValue,
                    preview: row["preview"]?.stringValue,
                    running: running,
                    fromCLI: row["source"]?.stringValue == "CORTEX_TRAJECTORY_SOURCE_CLI"
                ),
                reportsRunning: running
            )
        }
    }

    /// `実行中 · <title or latest prompt>`, marking sessions started from the `agy` CLI.
    public static func summarize(title: String?, preview: String?, running: Bool, fromCLI: Bool) -> String {
        let text = [title, preview]
            .compactMap { $0 }
            .map { ActivitySummary.truncate($0, limit: 70) }
            .first { !$0.isEmpty }
        let state = running ? "実行中" : "待機中"
        let origin = fromCLI ? "CLI" : nil
        return [state, origin, text].compactMap { $0 }.joined(separator: " · ")
    }

    /// First `file://` entry of the JSON array of workspace URIs.
    public static func workspacePath(_ json: String?) -> String? {
        guard
            let data = json?.data(using: .utf8),
            let uris = try? JSONSerialization.jsonObject(with: data) as? [String],
            let first = uris.first,
            let url = URL(string: first), url.isFileURL
        else { return nil }
        return url.path
    }

    /// `2026-12-09 02:37:36.974942+00:00` (fractional seconds and offset optional).
    public static func parseTimestamp(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        var value = text.replacingOccurrences(of: " ", with: "T")
        if !value.contains("+"), !value.hasSuffix("Z"), value.dropFirst(10).range(of: "-") == nil {
            value += "Z"
        }
        return ISO8601.parse(value)
    }

    /// The same layout as the stored timestamps, so SQLite can compare them as text.
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
