# Changelog

Versions follow semver. The build number (CFBundleVersion) is the git commit count, stamped by `make app`.

## 1.7.10 (2026-11-29)

- Highlights follow the match: the whole phrase, or else the longest part of it ("the account"), is
  highlighted strongly and the card's excerpt starts there; your other words get a light highlight. A lone
  connecting word ("the", "and") is no longer lit all over the card.

## 1.7.9 (2026-11-29)

- Search ranks in three groups: the whole phrase, then parts of it (two or more of the words side by side,
  longer parts first, shown even when the other words are missing), then every word apart. "the account opens"
  now also finds clips with just "the account" or "account opens", below the full phrase.

## 1.7.8 (2026-11-29)

- Better search ranking. Whole words now beat parts of words ("tom" ranks Tom above tomorrow and atomic), and
  words found apart are graded by how close together they are, whether they're in the typed order and on one
  line, instead of all tying and falling back to most recent.
- Connecting words (and, the, of, to…) are optional: "dear tom and jerry" also finds "Tom & Jerry, dear",
  ranked below clips that have every word. They're highlighted only as whole words, so "candy" isn't lit up.
- Ranking runs on raw bytes: ~6–20 ms per keystroke at 10,000 items (was up to seconds in the worst case).

## 1.7.7 (2026-11-29)

- ⌘A, ⌘X, ⌘V, ⌘Z and ⇧⌘Z work in the search field and in the rename, tags, edit and filter boxes. ⌘C copies
  selected text in the search field; with nothing selected there it still copies the selected card.

## 1.7.6 (2026-11-29)

- Search ranks results: the exact phrase first, then any case, then `odd_even` / `oddEven`, then the words on
  one line in order (`odd or even`), then the words anywhere. Ties stay most recent first.
- Words also match a clip's source app and type: `slack naveen` finds Slack clips that mention Naveen.
  `@slack` still keeps only Slack clips.
- While searching, cards show the matching part of long clips with matches highlighted; links highlight the
  match in the title and URL, and images matched by their text show a caption. Never on sensitive cards.
- Tab completion in the search field: a faded suggestion finishes the word from your history (never from
  sensitive clips), `/kinds`, `@apps` and `#tags`. Tab still cycles the type filter when there's nothing to accept.
- A rotating tip on the hint line shows one power feature each time the strip opens.

## 1.7.5 (2026-11-29)

- Faster with large histories: reloading 10,000 items takes ~6 ms instead of ~55 ms, so copying and
  opening the strip stay instant now that history keeps up to 10,000 items.
- The strip renders cards a page at a time and loads more as you scroll or arrow further right.
- Launch no longer re-checks every item for sensitive content each time; it does that once after the
  detection rules change, and in the background. Imported backups are checked right after import.

## 1.7.4 (2026-11-29)

- Sensitive items no longer expire by default. They are still blurred or masked, but stay in history like
  everything else. Settings → History → Sensitive items → Delete after has a new "Never" option (the default);
  pick a time to get the old behaviour back. Turning expiry off also clears the timer on items already flagged.
- History keeps up to 10,000 items by default (was 1,000), and 10,000 is now an option in Settings → History.

## 1.7.3 (2026-11-06)

- ⌘M and the ⋯ button now open a card panel styled like the pin picker: every action with a coloured icon and its key, in two columns. Type to filter, ↑↓ ←→ ↩ to choose, Esc to close. "Pin to…" opens the pin picker. Right-click is still the native menu, with the keys in its titles.
- The hint line sits closer to the cards (strip 12 pt shorter) and each key has its own soft colour, the same as in the card panel.

## 1.7.2 (2026-11-06)

- A quiet hint line under the cards, bottom right: ↩ Paste, ⇧↩ Plain (only for formatted items), ⌘P Pin, ⌘R Rename, ⌘I Info, ⌘K Actions (only where they apply), ⌘⇧⌫ Delete, ⌘M More. It fades out while the shortcut bar, plain-text banner or an editor is up. Switch it off in Settings → Appearance → Hints.
- The strip is 18 pt taller to make room for it.

## 1.7.1 (2026-11-06)

- Card menu without a right-click: a ⋯ button appears on the selected or hovered card, and ⌘M opens the same menu for the selected card. Right-click still works.
- Every item in that menu now shows its key, e.g. "Delete  (⌘⇧⌫)", "Tags…  (⌘T)", so it doubles as the place to learn the shortcuts.
- `ONLY="text" make uitest` runs just the UI tests whose name contains that text.

## 1.7.0 (2026-11-06)

Removed
- Jira smart action (and its Settings field). JWT, GitHub PR, timestamp, UUID, JSON/SQL and colour chips stay.
- Maccy import (Settings → Backup → From Maccy) and the Maccy-specific code. Pins you already imported stay.
- The shortcut-clash warning, in Settings, onboarding and at launch.
- Hold-⌘ edit mode (jiggle) and hold-⌥ board numbers; light sweep and neighbour parallax.
- 9 of the 15 bundled sounds. The six left are Paper Snap, Wood Knock, Glass Tick (copy), Soft Thud, Soft Pop (paste) and Whoosh (delete). Defaults are now Paper Snap / Soft Thud / Whoosh; anyone who had a removed sound selected gets the default.

Changed
- The shortcut bar is now one click or ⌘/ away: a keyboard button in the top bar (Esc closes it first).
- Hovering a card shows its ✕ delete button and ⌘1–9 badge (the selected card shows its badge too); the smart-action chip shows ⌘J on the selected or hovered card.
- Link previews follow "Redirecting…" stub pages (meta refresh), so the card shows the real page's title.

## 1.6.2 (2026-11-06)

- Opening the strip is faster. The staggered card entrance (the first ten cards springing in 35 ms apart, about half a second) is now off by default; turn it back on in Settings → Appearance → Opening the strip. The slide and fade are also shorter (0.13 s and 0.09 s, from 0.2 s and 0.16 s).
- The first open after launch no longer stalls 110–155 ms: the strip is rendered once, invisibly, a second after launch.
- `MYPASTE_PERF=1` also logs the open path (`show.*`), and `MYPASTE_UITEST_AUTOTOGGLE=n` opens and closes the strip n times by itself for timing runs.

## 1.6.1 (2026-11-05)

- One-line install: `scripts/install.sh` downloads the latest release (universal, Apple silicon + Intel), so you don't need developer tools. `--source` builds from a clone or a fresh checkout after checking for the Command Line Tools and Swift 6. `--uninstall [--purge]` removes it.
- `make dist` and `scripts/release.sh` build and publish that release.
- Builds with Swift 6.0/6.1 and pre-macOS 26 SDKs (Liquid Glass is compiled only when the SDK has it).

## 1.6.0 (2026-11-03)

- Removed Paste Stack entirely: the ⇧⌘C shortcut, the menu-bar item, the "Add to Paste Stack" card action, the HUD and the Settings switch. The leftover setting and stored shortcut are cleaned up on launch.
- The default Open shortcut is now ⇧⌘C (was ⇧⌘V). If you already recorded your own, it is kept.
- The shortcut-clash check now compares only your Open shortcut against other clipboard apps' defaults.
- UI tests no longer depend on the Open shortcut you recorded.

## 1.5.0 (2026-10-30)

- Open source under the MIT licence. README covers running it on your own Mac, with screenshots.
- The Jira site has no default; set yours in Settings to get Jira chips (existing settings are kept).
- Link titles decode more HTML entities (`&hellip;`, curly quotes, `&copy;`…); `&amp;lt;` no longer turns into `<`.

## 1.4.2 (2026-10-29)

- Masked items are searchable by their label: "account", "ifsc", "api key", "pan" and so on find them even though the value is hidden. Migration v3 re-indexes existing masked items.

## 1.4.1 (2026-10-29)

- Search from a pinboard tab now covers History and every pinboard, not just the open board. An "All boards" badge shows next to the search field while that's happening. Turn it off in Settings → Appearance → Pinboards → Search everywhere.

## 1.4.0 (2026-10-29)

- New sound pack: 15 WAVs (48 kHz/24-bit) rendered by `scripts/make-sounds.swift` (modal wood/glass,
  filtered noise, pitch-enveloped drops, small room reverb), loudness-matched to about -20 dBFS RMS.
  Copy: Wood Knock (new default), Soft Key, Glass Tick, Paper Snap, Bubble, Marimba, Classic Tick.
  Paste: Soft Pop, Water Drop, Thock, Chime. Delete: Whoosh, Crumple, Swipe, Soft Thud.
- Settings → Appearance → Sounds: pick any sound per event (auditions on selection), Play buttons, or
  "Choose…" your own audio file (copied into myPaste's data folder).

## 1.3.0 (2026-10-29)

- Import pins from Maccy (Settings → Backup): Maccy's pinned items land on a "Maccy" pinboard with their
  formatting, source app and copy dates. Reads a temporary copy of Maccy's store; safe to re-run.
- Sound effects: subtle synthesized clicks for copy, paste and delete. On at 40%, with volume, per-event
  switches and Play buttons in Settings → Appearance (silent during UI tests).

## 1.2.1 (2026-10-29)

- Paste Stack is now optional and off by default (Settings → Shortcuts). While off, ⇧⌘C isn't registered,
  its menu entries are hidden, and it's ignored by the shortcut-conflict check.
- Shortcuts pane re-checks for clashing apps when Paste Stack is switched on.
- UI tests run with their own wiped settings domain, so a test run never changes your preferences.

## 1.2.0 (2026-10-29)

- Quick pin: double-tap ⌃ in the strip pins the selected card; anywhere else it pins your latest copy.
  New pin picker with coloured board chips, 1–9, type-to-filter and ↩ to create a board.
- Board switching: ⇧⌘V again cycles tabs, ⌃Tab / ⌃⇧Tab, hold ⌥ to see ⌥0–9 numbers.
- Motion: gliding selection ring, light sweep, neighbour parallax, trackpad haptics.
- Settings → Appearance: a switch for each of the above (all off = 1.1 behaviour).
- Build: plain SwiftPM (Command Line Tools workaround removed); UI tests cover the new features.

## 1.1.0 (2026-10-29)

- Smart actions: JWT decode, Jira keys → open in Jira, UUIDs, Unix timestamps (IST), GitHub PR/issue refs.
- Quick Look: syntax-highlighted code; zoom and pan for images.
- Orphaned preview images are swept at launch.
- Accessibility-driven UI test suite (`make uitest`).
- Version and build shown in Settings → About; launch log records version and Accessibility status.
- Lowercase SQL is classified as code; Quick Look and overlays use an opaque surface on macOS 26.
- Build applies the Command Line Tools overlay only while the stale files exist.

## 1.0.0 (2026-10-29)

- Bottom strip with Liquid Glass, capture of text, rich text, links, images, files, colours, code, email, phone.
- Direct paste, Paste Stack, pinboards, tags, rename/edit, search with `/type @app #tag`.
- Sensitive detection with blur and expiry; PAN/Aadhaar/IFSC/UPI/account numbers masked.
- Hold ⌘ edit mode, hold ⇧ plain mode, ⌘K transforms, snippets with placeholders, undoable deletes.
- Link previews via Open Graph with LinkPresentation fallback, OCR for images.
- Settings redesign, onboarding, app icon, backup/export, local error and crash log.
