import Foundation

/// Antigravity quota, from `agy usage --json` (what the CLI's own `usage` command shows).
/// Models are grouped (Gemini; Claude and GPT); each group has a 5-hour and a weekly limit.
public enum AntigravityUsage {
    /// `agy` in the usual install locations; nil when it is not installed.
    public static func executable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        [
            home.appending(path: ".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `command.data.groups[].buckets[]` → `Gemini 5h`, `Gemini 7d`, `Claude/GPT 5h`, ….
    /// The CLI reports what is *left*; AgentPulse shows what is used.
    public static func parse(json data: Data) -> [UsageWindow]? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let command = root["command"] as? [String: Any],
            let payload = command["data"] as? [String: Any],
            let groups = payload["groups"] as? [[String: Any]]
        else { return nil }

        var windows: [UsageWindow] = []
        for group in groups {
            let groupName = shortName(group["name"] as? String ?? "")
            let buckets = (group["buckets"] as? [[String: Any]] ?? [])
                .sorted { rank($0["window"] as? String) < rank($1["window"] as? String) }
            for bucket in buckets {
                guard let remaining = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { continue }
                let window = bucket["window"] as? String ?? ""
                let used = max(0, min(100, (1 - remaining) * 100))
                windows.append(UsageWindow(
                    id: bucket["id"] as? String ?? "\(groupName)-\(window)",
                    label: "\(groupName) \(windowLabel(window))",
                    usedPercent: used,
                    resetsAt: ISO8601.parse(bucket["reset_time"] as? String),
                    note: remaining <= 0 ? "上限到達" : nil
                ))
            }
        }
        return windows.isEmpty ? nil : windows
    }

    /// Runs `agy usage --json`. Returns nil when agy is not installed, so the card is simply
    /// left out on Macs without Antigravity. The result is reused for 2 minutes: each call
    /// starts the CLI and waits ~5 s on the network.
    public static func fetch(now: Date = Date()) async -> ProviderUsage? {
        guard let agy = executable() else { return nil }
        if let cached = cache.value(now: now, maxAge: 120) { return cached }

        let bin = (agy as NSString).deletingLastPathComponent
        let result = Shell.run(
            agy, ["usage", "--json"],
            timeout: 30,
            environment: ["PATH": "\(bin):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
        )
        let usage: ProviderUsage
        if result.succeeded, let windows = parse(json: Data(result.stdout.utf8)) {
            usage = ProviderUsage(id: .antigravity, windows: windows, asOf: now, footnote: "agy usage から取得")
        } else if result.timedOut {
            usage = ProviderUsage(id: .antigravity, error: "agy usage が応答しませんでした")
        } else {
            usage = ProviderUsage(id: .antigravity, error: "agy usage を読めませんでした（agy でログインしてください）")
        }
        cache.store(usage, at: now)
        return usage
    }

    private static func shortName(_ group: String) -> String {
        switch group {
        case "Gemini Models": "Gemini"
        case "Claude and GPT models": "Claude/GPT"
        default: group.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
        }
    }

    private static func windowLabel(_ window: String) -> String {
        switch window {
        case "5h": "5h"
        case "weekly": "7d"
        default: window
        }
    }

    private static func rank(_ window: String?) -> Int { window == "5h" ? 0 : 1 }

    private static let cache = UsageCache()
}

/// The last result and when it was taken.
private final class UsageCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entry: (date: Date, usage: ProviderUsage)?

    func value(now: Date, maxAge: TimeInterval) -> ProviderUsage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry, now.timeIntervalSince(entry.date) < maxAge else { return nil }
        return entry.usage
    }

    func store(_ usage: ProviderUsage, at date: Date) {
        lock.lock()
        entry = (date, usage)
        lock.unlock()
    }
}
