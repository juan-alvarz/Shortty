# Changelog notes

Critical changes only: behavior users notice, data or settings formats, architecture moves. Newest first.

- **2026-12-31** · Fifth layout, Guided (`editorLayout` = `guided`; older versions read it as Classic). With it on, the menu bar icon opens a capture panel instead of the menu. UserDefaults `toolNamesHidden` (Bool) folds its tool names. The menu bar icon is two `MenuBarExtra` scenes, one inserted at a time.
- **2026-12-29** · Blur gains Private Info; GIF recordings can be trimmed (`trim` in the saved edits; older ones still decode). New setting: UserDefaults `exportsAt1x` (Bool, default false). History format: a Retina capture is `<timestamp>@2x.png`. Two rows' narrowest window is 1000 pt (was 920) to fit Blur's options.
- **2026-12-28** · New editor tool Copy Text (`Y`). Capture Text's output changed with it: `- ` lists, blank lines at gaps, wrapped list items joined. Classic's narrowest window is 990 pt (was 920) to fit the toolbar.
- **2026-11-13** · GIF recording: actions GIF Region, GIF Screen and GIF Window (hotkey ids 11–13), UserDefaults `gifDuration` (Int, 1–30, default 5). History format: a recording is `<timestamp>.gif`, with the same `.json` and `.preview.png` beside it. The editor gains a playback bar for them. The menu's "Cancel Lazy Shot" is now "Cancel Countdown". Settings → Shortcuts scrolls.
- **2026-11-12** · Report in the recent-captures strip records editor events (`BugReport`) to `~/Library/Caches/com.shortty.Shortty/Reports`. A thumbnail cell takes clicks over its whole area; its picture takes none.
- **2026-11-09** · New setting: UserDefaults `showsCursor` (Bool, default false) draws the pointer into captures.
- **2026-11-09** · Recent captures: ‹ › arrows step between captures; thumbnails show the pointing hand. All panel focus goes through `AppPresence.focus(_:)`, which goes by the window server's key focus (`AppPresence.holdsKeyboard`), not AppKit's.
- **2026-11-03** · OpenSpec removed (`openspec/`, its skills and commands). Project memory lives in `docs/memory/`.
- **2026-11-03** · Install target is `/Applications/Shortty.app` for every account. `install.sh --profile-only` is gone; delete old `~/Applications/Shortty.app` copies.
- **2026-11-03** · New setting: UserDefaults `historyLimit` (Int, 1–50, default 20) replaces the fixed 20-capture history.
- **2026-11-03** · Editor: marquee selects only fully enclosed items, pictures included. Double-click empty space with Select starts text. Unreadable history captures show a red "!".
- **2026-10-29** · Settings: the About tab is gone. The icon, name and version (linked to its release notes) head General.
- **2026-10-29** · Dragging from Recent captures hands over a rendered PNG with the edits, not the raw capture file.
- **2026-10-28** · Steps gained an optional `tip` (saved edits). Edits saved before that still decode.
- **2026-10-24** · History format: `<timestamp>.png`, plus `<timestamp>.json` (Codable `SavedEdits`) and `<timestamp>.preview.png` when edited, in `~/Library/Caches/com.shortty.Shortty/History`.
- **2026-10-23** · No capture shortcuts by default; the user records each one.
- **2026-10-22** · Bundle id is `com.shortty.Shortty` (was `com.socialgoodsoftware…`). This moved the defaults domain and reset the Screen Recording grant.
