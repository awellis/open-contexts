import Foundation

/// What a search query has learned to put first.
public enum SearchTarget: Equatable {
    /// Every window of this app (`WindowInfo.appID`).
    case app(String)
    /// This one window (`WindowInfo.id`), for as long as it exists.
    case window(String)

    func contains(_ window: WindowInfo) -> Bool {
        switch self {
        case let .app(appID): window.appID == appID
        case let .window(id): window.id == id
        }
    }
}

/// Remembers the latest pick for each typed query, and moves that pick to the front next time.
public final class SearchMemory {
    private struct Entry {
        var target: SearchTarget
        var lastUsed: Date
    }

    /// Only app picks are saved; window IDs do not survive a restart.
    private struct SavedApp: Codable {
        let query: String
        let appID: String
        let lastUsed: Date
    }

    private struct SavedFile: Codable {
        var apps: [SavedApp]
    }

    public static let maximumSavedApps = 500

    private let fileURL: URL
    private let now: () -> Date
    private var entries: [String: Entry] = [:]

    public init(fileURL: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL ?? Self.defaultFileURL
        self.now = now
        load()
    }

    public static func normalize(_ query: String) -> String {
        query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public func target(for query: String) -> SearchTarget? {
        entries[Self.normalize(query)]?.target
    }

    /// A query that matches the app name remembers the app; any other query remembers the window.
    public func record(query: String, window: WindowInfo) {
        let key = Self.normalize(query)
        guard !key.isEmpty else { return }
        let target: SearchTarget = WindowSearch.matchesAppName(window.appName, query: key)
            ? .app(window.appID) : .window(window.id)
        let replacedApp: Bool
        if case .app = entries[key]?.target { replacedApp = true } else { replacedApp = false }
        entries[key] = Entry(target: target, lastUsed: now())
        if case .app = target { save() } else if replacedApp { save() }
    }

    /// Moves the remembered target's matches to the front, keeping every other order unchanged.
    /// An app's windows follow `windowOrder` (window IDs, most recent first) rather than match score.
    /// With `withinSections`, each run of matches on the same desktop is reordered on its own.
    public func promote(_ matches: [WindowSearch.Match], query: String, windowOrder: [String] = [],
                        withinSections: Bool = false) -> [WindowSearch.Match] {
        guard let target = target(for: query) else { return matches }
        let recency = Dictionary(windowOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        func partition(_ run: ArraySlice<WindowSearch.Match>) -> [WindowSearch.Match] {
            var picked = run.filter { target.contains($0.window) }
            if case .app = target, !recency.isEmpty {
                picked = picked.enumerated().sorted {
                    let lhs = recency[$0.element.window.id] ?? Int.max, rhs = recency[$1.element.window.id] ?? Int.max
                    return lhs == rhs ? $0.offset < $1.offset : lhs < rhs
                }.map(\.element)
            }
            return picked + run.filter { !target.contains($0.window) }
        }
        guard withinSections else { return partition(matches[...]) }
        var result: [WindowSearch.Match] = []
        var start = matches.startIndex
        while start < matches.endIndex {
            let space = matches[start].window.space?.id
            let end = matches[start...].firstIndex { $0.window.space?.id != space } ?? matches.endIndex
            result += partition(matches[start..<end])
            start = end
        }
        return result
    }

    public func prune(liveWindowIDs: Set<String>) {
        entries = entries.filter { _, entry in
            if case let .window(id) = entry.target { return liveWindowIDs.contains(id) }
            return true
        }
    }

    private func load() {
        // A missing or unreadable file starts empty; the next save replaces it.
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(SavedFile.self, from: data) else { return }
        for app in file.apps {
            entries[Self.normalize(app.query)] = Entry(target: .app(app.appID), lastUsed: app.lastUsed)
        }
    }

    private func save() {
        var apps = entries.compactMap { query, entry -> SavedApp? in
            guard case let .app(appID) = entry.target else { return nil }
            return SavedApp(query: query, appID: appID, lastUsed: entry.lastUsed)
        }.sorted { $0.lastUsed > $1.lastUsed }
        if apps.count > Self.maximumSavedApps {
            for dropped in apps[Self.maximumSavedApps...] { entries[dropped.query] = nil }
            apps.removeSubrange(Self.maximumSavedApps...)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try encoder.encode(SavedFile(apps: apps)).write(to: fileURL, options: .atomic)
        } catch {
            // Learning is a convenience; a failed save only means the pick is forgotten after a restart.
        }
    }

    private static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenContexts", isDirectory: true)
            .appendingPathComponent("search-memory.json")
    }
}
