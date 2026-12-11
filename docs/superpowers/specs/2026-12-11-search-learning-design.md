# Search learning

## Intent

Typing a short query and picking a result should teach the switcher. Next time the same query
puts that result first. Example: `ff` currently ranks Firefox below any title containing "ff",
because its two f's only form a fuzzy match.

## Behaviour

- **What is learned depends on what the query matched.** If the query matches the app name on its
  own (`ff` → Firefox, `gh` → Ghostty), the app is remembered and all its matching windows move
  to the top, most recent first. Otherwise (`worth` → the Ghostty window "π - worthreading"),
  that specific window is remembered.
- **One pick is enough.** The latest pick for a query replaces the earlier one.
- **Only the exact query counts** (trimmed, case-insensitive). `ff` and `fi` are separate. Each
  query has at most one remembered target.
- **It only applies while the target still matches.** A remembered target that doesn't match
  the current query is ignored, so searches behave as they do today.
- **Learning needs a typed query.** Committing with an empty query teaches nothing. Picks count
  both from the search shortcut and from typing while holding the switcher modifier, and
  whether you commit with Return, by releasing the modifier, or by clicking.
- **Remembered windows last only as long as the window exists.** They're kept in memory by
  window ID and removed when the window closes. Remembered apps are saved across restarts.

## Approaches

1. **A separate memory applied after ranking (chosen).** A store maps each query to its target.
   After `WindowSwitcher.filter` ranks results, that target's matches move to the front. Scoring
   is unchanged, and searches you haven't taught behave exactly as before.
2. A bonus inside the match score. Rejected: it would tie the learning to the scoring numbers,
   so a later tweak could quietly break it.
3. Frequency and recency counts, like Spotlight. Rejected: "last pick wins" was agreed, and this
   is harder to predict.

## Shape

- `SearchMemory` in `OpenContextsCore`: record a pick (query + target) and promote a target's
  matches within a result list. Unit tests sit next to `WindowSearch` tests.
- `AppController` records the pick when a switcher with a non-empty query commits a window. It
  applies the promotion in `filterSwitcherWindows`, and it prunes window targets when
  `windowService.windows` no longer contains them.
- Remembered apps are saved to `search-memory.json` next to `groups.json`.

## Builder's calls (marked as mine)

- **"Group by desktop" order:** promote only within the target's own desktop section, so the
  desktop headers stay intact.
- **Cap:** keep at most 500 remembered apps, dropping the least recently used.
- **"Matches the app name on its own":** every query token matches `appName` under the existing
  matching rules.
- **Group scope:** promotion applies to whatever list is shown, including inside a group.
