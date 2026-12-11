# Search Learning Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Picking a result for a typed query makes that result rank first for the same query next time.

**Architecture:** A new `SearchMemory` type in `OpenContextsCore` maps normalized queries to a target, either an app or a window. `AppController` records a pick when a switcher with a non-empty query commits a window. It applies the memory after `WindowSwitcher.filter` ranks results, moving the target's matches to the front. Remembered apps are saved to JSON. Remembered windows live in memory and are pruned when the window closes.

**Tech Stack:** Swift 5.9, SwiftPM, XCTest, Foundation `JSONEncoder`.

**Spec:** `docs/superpowers/specs/2026-12-11-search-learning-design.md`

## Global Constraints

- macOS 13 floor (`Package.swift`), no new dependencies.
- Search scoring in `WindowSearch` must not change. Results with no remembered target must be identical to today's.
- One target per query. The latest pick replaces the earlier one.
- Query normalization: trim, lowercase, collapse internal whitespace to one space. An empty normalized query never records or promotes.
- Persist only app targets, to `~/Library/Application Support/OpenContexts/search-memory.json`. Keep at most 500, dropping the least recently used.
- Window targets are kept by `WindowInfo.id` and removed when the window is gone.
- User git rule: no AI attribution in commits. Commit only when the user asks.

## Review Focus

1. Same query with different case or spacing (`"FF "`, `"ff"`, `"f  f"` vs `"f f"`) must hit the same memory → test in Task 1.
2. Typing further (`ffx`) so the target no longer matches → list unchanged and nothing hidden or added → test in Task 1.
3. A remembered window closes, or a new window reuses nothing → after prune, nothing is promoted for that query → test in Task 1.
4. Missing or corrupt `search-memory.json` → starts empty, no crash, and the next save writes a valid file → test in Task 2.
5. "Group by desktop" order → promotion stays inside the target's desktop section, so each desktop's results remain contiguous → test in Task 1.

---

### Task 1: SearchMemory: record and promote (in memory)

**Files:**
- Modify: `Sources/OpenContextsCore/WindowSearch.swift` (add one public helper)
- Create: `Sources/OpenContextsCore/SearchMemory.swift`
- Test: `Tests/OpenContextsCoreTests/SearchMemoryTests.swift`

**Interfaces:**
- Produces:
  - `WindowSearch.matchesAppName(_ appName: String, query: String) -> Bool`: true when every whitespace-separated token matches `appName` under the existing `matchText` rules.
  - `public enum SearchTarget: Equatable { case app(String) /* appID */; case window(String) /* WindowInfo.id */ }`
  - `public final class SearchMemory` with:
    - `public init(fileURL: URL? = nil, now: @escaping () -> Date = Date.init)`. Task 1 ignores `fileURL`; Task 2 uses it. Tests pass a temp URL.
    - `public func record(query: String, window: WindowInfo)`: `.app(window.appID)` if `WindowSearch.matchesAppName(window.appName, query:)`, otherwise `.window(window.id)`.
    - `public func target(for query: String) -> SearchTarget?`
    - `public func promote(_ matches: [WindowSearch.Match], query: String, withinSections: Bool = false) -> [WindowSearch.Match]`
    - `public func prune(liveWindowIDs: Set<String>)`: removes `.window` targets whose ID is absent.
    - `public static func normalize(_ query: String) -> String`

- [ ] **Step 1: Write the failing tests** in `SearchMemoryTests.swift`. Use a `window(_ id:, app:, title:, space:)` helper like `WindowSearchTests`, and a temp file URL.

```swift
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
func testQueryNormalization() {          // Review Focus 1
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
}
func testLatestPickReplaces() {
    let memory = SearchMemory(fileURL: tempURL())
    memory.record(query: "ff", window: window("w1", app: "Firefox", title: "Docs"))
    memory.record(query: "ff", window: window("d1", app: "Diff", title: "x"))   // "ff" matches "Diff" → app
    XCTAssertEqual(memory.target(for: "ff"), .app("Diff"))
}
func testPromoteMovesAppMatchesFirstKeepingOrder() {
    // windows: diff title "diff view" (app Editor), Firefox f1, Firefox f2, "staff" (app Mail)
    // memory: "ff" → .app("Firefox")
    // expected ids after promote(WindowSearch.filter(windows, query: "ff"), query: "ff"):
    // ["f1", "f2", then the remaining matches in their original filtered order]
}
func testPromoteWithoutTargetIsIdentity()       // results equal WindowSearch.filter output, same ids and order
func testPromoteIgnoresTargetThatNoLongerMatches() {   // Review Focus 2
    // record "ff" → .app("Firefox"); promote(filter(windows, "ffx"), query: "ffx") == filter(windows, "ffx")
    // and promote(filter(windows, "zzz"), query: "ff") contains no Firefox window
}
func testPruneDropsClosedWindowTargets() {       // Review Focus 3
    // record "worth" → .window("g1"); prune(liveWindowIDs: ["g2"]); XCTAssertNil(target(for: "worth"))
    // app targets survive prune
}
func testPromoteWithinSectionsKeepsDesktopsContiguous() {   // Review Focus 5
    // matches ordered [s1:a, s1:b, s2:c, s2:target]; withinSections: true
    // → [s1:a, s1:b, s2:target, s2:c] (section = window.space?.id)
}
```

- [ ] **Step 2: Run** `swift test --filter SearchMemoryTests`. Expected: build failure, `cannot find 'SearchMemory'`.

- [ ] **Step 3: Implement** `matchesAppName` in `WindowSearch.swift`, reusing the private `matchText`. Implement `SearchMemory` in `SearchMemory.swift` with storage `[String: Entry]`, where `Entry` holds `target` and `lastUsed: Date`. `promote` is a stable partition: matches whose window satisfies the target (`.app` → `appID ==`, `.window` → `id ==`) go first. With `withinSections`, partition each contiguous run of equal `window.space?.id` separately.

- [ ] **Step 4: Run** `swift test --filter SearchMemoryTests` and then `swift test`. Expected: all pass, and existing `WindowSearchTests` are unchanged and passing.

- [ ] **Step 5: Commit** (when the user asks): `Add SearchMemory for learned search picks`

### Task 2: Persist remembered apps

**Files:**
- Modify: `Sources/OpenContextsCore/SearchMemory.swift`
- Test: `Tests/OpenContextsCoreTests/SearchMemoryTests.swift`

**Interfaces:**
- Consumes: `SearchMemory` from Task 1.
- Produces: no new API. `init` loads from `fileURL ?? Application Support/OpenContexts/search-memory.json`. `record` saves after any change that touches an app target, including a window target replacing an app target.

- [ ] **Step 1: Write the failing tests**

```swift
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
    // record "gh" → .app("Ghostty"), then record "gh" with a window whose app is not "gh"-matching → reload → nil
}
func testCapKeepsMostRecent500Apps() {
    // injected clock increasing by 1 s per record; record 501 distinct queries "q0"..."q500" with apps "q0"..."q500"
    // reload → target(for: "q0") == nil, target(for: "q500") == .app("q500"), target(for: "q1") == .app("q1")
}
func testCorruptFileStartsEmptyAndRecovers() {   // Review Focus 4
    // write "not json" to url; SearchMemory(fileURL: url).target(for: "ff") == nil
    // record "ff" → Firefox; reload → .app("Firefox")
}
```

- [ ] **Step 2: Run** `swift test --filter SearchMemoryTests`. Expected: the reload tests fail.

- [ ] **Step 3: Implement.** Save as `{"apps":[{"query":…,"appID":…,"lastUsed":…}]}` with `JSONEncoder` (ISO 8601 dates). Write atomically and create the directory if needed. On load error, start empty. Trim to 500 by `lastUsed` when saving.

- [ ] **Step 4: Run** `swift test`. Expected: all pass.

- [ ] **Step 5: Commit** (when the user asks): `Save learned app picks across restarts`

### Task 3: Wire into the switcher, and document it

**Files:**
- Modify: `Sources/OpenContexts/AppController.swift`: property, `filterSwitcherWindows`, `finishSwitcher(activating:)`, `observeState()` windows sink
- Modify: `README.md`, `README.zh-CN.md` (Search bullet, line ~100), `CHANGELOG.md` (Unreleased → Added, English and 中文)

**Interfaces:**
- Consumes: `SearchMemory.record`, `.promote`, `.prune` from Task 1.

- [ ] **Step 1: Add** `private let searchMemory = SearchMemory()` to `AppController`.
- [ ] **Step 2: In `filterSwitcherWindows`**, pass the `WindowSwitcher.filter` result through `searchMemory.promote(_, query: searchQuery, withinSections: settings.showWindowsFromAllDesktops && settings.allDesktopsWindowOrder == .groupedByDesktop)`.
- [ ] **Step 3: In `finishSwitcher(activating:)`**, before the state is cleared: if `id` is non-nil and `switchingResults` contains it, call `searchMemory.record(query: searchQuery, window: thatMatch.window)`. This covers Return, modifier release and click, which all go through `finishSwitcher`.
- [ ] **Step 4: In the `windowService.$windows` sink**, call `searchMemory.prune(liveWindowIDs: Set(windows.map(\.id)))`.
- [ ] **Step 5: Docs.** README Search bullet: "The switcher learns: after you pick a result for a query, the same query puts it first next time. A query that matches the app name (`ff` → Firefox) remembers the app; otherwise it remembers that window while it stays open." Add a matching Chinese sentence and a CHANGELOG entry in both languages.
- [ ] **Step 6: Verify.** `swift build` (no errors), `swift test` (all pass), `$(swift build --show-bin-path)/OpenContexts --self-check` (exit 0).
- [ ] **Step 7: Manual check** after `./scripts/build-app.sh debug && ./scripts/install-app.fish`:
  - Type `ff` and arrow to Firefox, then commit. Type `ff` again and Firefox is first.
  - Type a Ghostty title fragment and pick that window. It's first next time. Close it, and the fragment ranks as before.
  - Restart the app. `ff` still puts Firefox first.
- [ ] **Step 8: Commit** (when the user asks): `Learn search picks in the switcher`
