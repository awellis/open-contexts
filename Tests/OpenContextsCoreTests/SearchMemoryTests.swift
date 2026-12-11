import Foundation
import XCTest
@testable import OpenContextsCore

final class SearchMemoryTests: XCTestCase {
    private func window(_ id: String, app: String, title: String, space: UInt64? = nil) -> WindowInfo {
        WindowInfo(id: id, appID: app, appName: app, title: title, processID: 1,
                   space: space.map { WindowSpace(id: $0, index: Int($0), isCurrent: $0 == 1) })
    }

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("SearchMemoryTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("search-memory.json")
    }

    private let windows: [WindowInfo] = [
        WindowInfo(id: "diff", appID: "Editor", appName: "Editor", title: "diff view", processID: 1),
        WindowInfo(id: "f1", appID: "Firefox", appName: "Firefox", title: "Docs", processID: 2),
        WindowInfo(id: "f2", appID: "Firefox", appName: "Firefox", title: "Mail", processID: 2),
        WindowInfo(id: "staff", appID: "Mail", appName: "Mail", title: "staff list", processID: 3)
    ]

    // MARK: Recording

    func testAppNameQueryRemembersApp() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "ff", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertEqual(memory.target(for: "ff"), .app("Firefox"))
    }

    func testTitleQueryRemembersWindow() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "worth", window: window("g1", app: "Ghostty", title: "π - worthreading"))
        XCTAssertEqual(memory.target(for: "worth"), .window("g1"))
    }

    func testQueryNormalization() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: " FF ", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertEqual(memory.target(for: "ff"), .app("Firefox"))
        memory.record(query: "f  f", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertEqual(memory.target(for: "f f"), .app("Firefox"))
    }

    func testEmptyQueryRecordsNothing() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "  ", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertNil(memory.target(for: ""))
        XCTAssertNil(memory.target(for: "  "))
    }

    func testLatestPickReplaces() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "ff", window: window("w1", app: "Firefox", title: "Docs"))
        // "ff" sits mid-word in "Diff", so this pick remembers the window, replacing the Firefox app.
        memory.record(query: "ff", window: window("d1", app: "Diff", title: "x"))
        XCTAssertEqual(memory.target(for: "ff"), .window("d1"))
    }

    // MARK: Promotion

    func testPromoteMovesAppMatchesFirstKeepingOrder() {
        let memory = SearchMemory(fileURL: tempURL())
        let ranked = WindowSearch.filter(windows, query: "ff")
        XCTAssertNotEqual(ranked.first?.window.appID, "Firefox", "precondition: Firefox does not rank first today")
        memory.record(query: "ff", window: windows[1])
        let promoted = memory.promote(ranked, query: "ff").map(\.window.id)
        let rest = ranked.map(\.window.id).filter { $0 != "f1" && $0 != "f2" }
        XCTAssertEqual(promoted, ["f1", "f2"] + rest)
    }

    func testPromoteWithoutTargetIsIdentity() {
        let memory = SearchMemory(fileURL: tempURL())
        let ranked = WindowSearch.filter(windows, query: "ff")
        XCTAssertEqual(memory.promote(ranked, query: "ff").map(\.window.id), ranked.map(\.window.id))
        XCTAssertEqual(memory.promote(ranked, query: "").map(\.window.id), ranked.map(\.window.id))
    }

    func testPromoteIgnoresTargetThatNoLongerMatches() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "ff", window: windows[1])
        let longer = WindowSearch.filter(windows, query: "ffx")
        XCTAssertEqual(memory.promote(longer, query: "ffx").map(\.window.id), longer.map(\.window.id))
        let other = WindowSearch.filter(windows, query: "staff")
        let promoted = memory.promote(other, query: "ff")
        XCTAssertEqual(promoted.map(\.window.id), other.map(\.window.id))
        XCTAssertFalse(promoted.contains { $0.window.appID == "Firefox" })
    }

    func testPromoteWindowTarget() {
        let memory = SearchMemory(fileURL: tempURL())
        let ghostty = [window("g1", app: "Ghostty", title: "π - modelminds"),
                       window("g2", app: "Ghostty", title: "π - worthreading"),
                       window("g3", app: "Ghostty", title: "π - work notes")]
        memory.record(query: "wor", window: ghostty[2])
        let ranked = WindowSearch.filter(ghostty, query: "wor")
        XCTAssertEqual(memory.promote(ranked, query: "wor").first?.window.id, "g3")
    }

    func testPruneDropsClosedWindowTargets() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "worth", window: window("g1", app: "Ghostty", title: "π - worthreading"))
        memory.record(query: "ff", window: window("f1", app: "Firefox", title: "Docs"))
        memory.prune(liveWindowIDs: ["g2"])
        XCTAssertNil(memory.target(for: "worth"))
        XCTAssertEqual(memory.target(for: "ff"), .app("Firefox"))
    }

    func testPromoteWithinSectionsKeepsDesktopsContiguous() {
        let memory = SearchMemory(fileURL: tempURL())
        let grouped = [window("a", app: "Notes", title: "alpha", space: 1),
                       window("b", app: "Notes", title: "beta", space: 1),
                       window("c", app: "Notes", title: "gamma", space: 2),
                       window("t", app: "Notes", title: "target", space: 2)]
        memory.record(query: "a", window: grouped[3])
        let ranked = grouped.compactMap { WindowSearch.match($0, query: "a") }
        XCTAssertEqual(ranked.map(\.window.id), ["a", "b", "c", "t"])
        XCTAssertEqual(memory.promote(ranked, query: "a", withinSections: true).map(\.window.id),
                       ["a", "b", "t", "c"])
        XCTAssertEqual(memory.promote(ranked, query: "a").map(\.window.id), ["t", "a", "b", "c"])
    }

    func testAppPicksOrderByRecencyNotScore() {
        let memory = SearchMemory(fileURL: tempURL())
        // Most recent first: f1 has no "ff" in its title, f2 does and scores higher.
        let recent = [WindowInfo(id: "f1", appID: "Firefox", appName: "Firefox", title: "Docs", processID: 2),
                      WindowInfo(id: "f2", appID: "Firefox", appName: "Firefox", title: "Diff · PR #12", processID: 2),
                      WindowInfo(id: "staff", appID: "Mail", appName: "Mail", title: "staff list", processID: 3)]
        memory.record(query: "ff", window: recent[0])
        let ranked = WindowSearch.filter(recent, query: "ff")
        XCTAssertEqual(ranked.first?.window.id, "f2", "precondition: the 'ff' title outranks the recent window")
        XCTAssertEqual(memory.promote(ranked, query: "ff", windowOrder: recent.map(\.id)).map(\.window.id),
                       ["f1", "f2", "staff"])
    }

    func testLooseAppNameMatchRemembersWindow() {
        let memory = SearchMemory(fileURL: tempURL())
        memory.record(query: "home", window: window("c1", app: "Google Chrome", title: "Home Assistant"))
        XCTAssertEqual(memory.target(for: "home"), .window("c1"))
        memory.record(query: "chr", window: window("c1", app: "Google Chrome", title: "Home Assistant"))
        XCTAssertEqual(memory.target(for: "chr"), .app("Google Chrome"))
    }

    // MARK: Persistence

    func testAppTargetsSurviveReload() {
        let url = tempURL()
        SearchMemory(fileURL: url).record(query: "ff", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertEqual(SearchMemory(fileURL: url).target(for: "ff"), .app("Firefox"))
    }

    func testWindowTargetsAreNotPersisted() {
        let url = tempURL()
        SearchMemory(fileURL: url).record(query: "worth", window: window("g1", app: "Ghostty", title: "π - worthreading"))
        XCTAssertNil(SearchMemory(fileURL: url).target(for: "worth"))
    }

    func testWindowPickReplacingAppIsPersisted() {
        let url = tempURL()
        let memory = SearchMemory(fileURL: url)
        memory.record(query: "gh", window: window("g1", app: "Ghostty", title: "π - modelminds"))
        XCTAssertEqual(SearchMemory(fileURL: url).target(for: "gh"), .app("Ghostty"))
        memory.record(query: "gh", window: window("x1", app: "Notes", title: "github issues"))
        XCTAssertEqual(memory.target(for: "gh"), .window("x1"))
        XCTAssertNil(SearchMemory(fileURL: url).target(for: "gh"))
    }

    func testCapKeepsMostRecent500Apps() {
        let url = tempURL()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let memory = SearchMemory(fileURL: url, now: {
            clock = clock.addingTimeInterval(1)
            return clock
        })
        for index in 0...500 {
            memory.record(query: "q\(index)", window: window("w\(index)", app: "q\(index)", title: ""))
        }
        let reloaded = SearchMemory(fileURL: url)
        XCTAssertNil(reloaded.target(for: "q0"))
        XCTAssertEqual(reloaded.target(for: "q1"), .app("q1"))
        XCTAssertEqual(reloaded.target(for: "q500"), .app("q500"))
    }

    func testCorruptFileStartsEmptyAndRecovers() throws {
        let url = tempURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let memory = SearchMemory(fileURL: url)
        XCTAssertNil(memory.target(for: "ff"))
        memory.record(query: "ff", window: window("w1", app: "Firefox", title: "Docs"))
        XCTAssertEqual(SearchMemory(fileURL: url).target(for: "ff"), .app("Firefox"))
    }
}
