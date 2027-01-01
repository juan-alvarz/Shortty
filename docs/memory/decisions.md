# Decisions

Newest first. Each: what was decided, why, and what was rejected.

## 2026-12-31 · Guided: a fifth layout, and the only one that changes capturing
- **Decision:** named tools grouped by purpose, one options bar in words, and a capture panel (Photo, Timer, GIF) that replaces the
  menu bar menu while Guided is on. Classic stays the default. Shape and Copy Text stand for two tools each, which stay separate in
  `EditorModel.Tool`; `.backdrop` and `.insert` are tools that only show their options, and the other layouts never see them.
- **Why:** the user liked it in an interactive prototype and asked for it next to the other layouts, not in place of one.
- **New Capture closes the editor** instead of hiding it, so the app behind is in front again (Front window needs that).
- **Two `MenuBarExtra` scenes:** one scene can't be both a menu and a panel. `isInserted` picks one, but it also lets people ⌘-drag
  the icon off the menu bar, so the binding puts it straight back.
- **Rejected:** the prototype's new Settings pages, its Area/Window switch while selecting, and clicking a word in Text Card (not
  part of a layout); the system color picker (the sliders, hex field and eyedropper are already there, behind More).

## 2026-12-29 · Private Info: patterns, leaning toward hiding
- **Decision:** a button in Blur's options reads the whole picture and hides emails, phone numbers, card numbers and API
  keys, each as its own blur or erase. A number that only looks like a phone or a card is hidden too. Blur blocks are at
  least half the text's height, so large letters don't stay readable at a low strength.
- **Why:** a wrong guess is one Delete away; a missed one gets shared. The notice always asks to check the picture.
- **Rejected:** names, addresses and passwords (no shape to go by, so the button would promise too much); checking card
  numbers' checksum (one misread digit and the card stays visible); every frame of a GIF (up to 300 reads).

## 2026-12-29 · GIF trim is an edit, like the crop
- **Decision:** `SavedEdits.trim` holds the frames kept; the file keeps all of them. Handles sit in the playback bar.
- **Rejected:** rewriting the recording (can't be undone, and re-encodes it twice once it's drawn on).

## 2026-12-29 · Export at 1× only halves captures known to be Retina
- **Decision:** one switch (`exportsAt1x`), in Settings and as a click on the picture's size. The scale is taken at capture
  time and kept in the file name as `@2x`.
- **Why:** with a Retina and a 1× screen side by side, halving everything would ruin the captures from the 1× one.
- **Rejected:** the density metadata in the file (`screencapture` writes none, checked on macOS 15.7; adding it means
  re-encoding every capture); a choice asked on each export.

## 2026-12-29 · Report keeps writing key presses to the system log
- **Decision:** `BugReport` logs the editor's key codes readably, also while text is typed on a capture. Kept on purpose.
- **Why:** a key that misbehaves couldn't be found otherwise, and nothing leaves the Mac: Shortty never sends the log anywhere.
- **Rejected:** logging only that a key was pressed.

## 2026-12-28 · Copy Text: plain text with lists, the same for Capture Text
- **Decision:** the editor's Copy Text tool and the Capture Text action share `TextRecognition.readable`, and `PlainText`
  writes what it finds: line breaks kept, one blank line where the picture has a gap, bullets as `- item`, numbers as they
  are, a wrapped list item joined. Nested bullets come out flat. A QR code in the area still wins over the text.
- **Why:** the user first thought of detecting Markdown, then settled on plain content that recognizes list items. The same
  area should give the same text from either place.
- **Bullets are also looked for in the pixels:** Vision reads most as "•" or "-", but often drops one more than about a
  letter's height from its text (`Pixels.bullet`, only at the start of a row, where icons are rarer).
- **Limits:** columns side by side are read across, row by row. A small round icon before a line reads as a bullet.
- **Rejected:** Markdown headings, bold and tables; joining wrapped paragraphs (only list items are).

## 2026-11-13 · GIF recordings: one length, the lazy countdown, edited like a screenshot
- **Decision:** GIF Region, Screen and Window run the lazy countdown, then record a fixed rectangle with `screencapture -v -R`
  for Settings → Shortcuts → Length (Stop Recording in the menu, or the same shortcut, ends it sooner and keeps it).
  `GIF` turns the movie into a 10 fps GIF at 1× with ImageIO. It's then a capture like any other: kept in the history as
  `<timestamp>.gif`, opened in the editor or on the card. The editor shows one frame, with a play button and a frame
  slider in a bar under the picture; edits don't change over time and are drawn on every frame when the GIF is copied,
  saved or dragged out.
- **Why:** the user wanted the simplest recording (a maximum length and the lazy countdown, nothing else), then expected
  the GIF in the recent captures, edited "as a normal PNG". `image.rendering(annotations, crop:, backdrop:)` already draws
  the edits on any picture, so a GIF is that call once a frame.
- **Rejected:** a length per mode; ScreenCaptureKit (`SCStream` follows a moving window, but it's a recorder to write and
  keep); our own GIF encoder (it would lift the memory budget, see known issues); GIFs saved straight to the save folder
  with their own card, outside the editor and the history (built first, then replaced); edits that appear partway
  through or follow motion (a timeline); the playback controls inside each layout's bars (one bar under the canvas
  serves all four).

## 2026-11-09 · Pointer setting skips quiet frames
- **Decision:** Settings → Show the pointer in screenshots: Shortty draws `NSCursor.currentSystem` into area, lazy area,
  repeat, screen and active-window captures (`ScreenCapture.Pointer`), taken at the shutter; a dragged area takes it from
  before the selector opened. Not into `frame(of:)`, window-by-click or inserted pictures.
- **Why:** a pointer in scrolling-capture frames breaks stitching, and in Capture Text it can cover the text being read.
- **Rejected:** `screencapture -C`. On macOS 15.7 it drew nothing with `-R` (checked in the installed app, lazy area with the
  pointer inside), and it isn't allowed with `-i`.

## 2026-11-09 · Report records events instead of asking for steps
- **Decision:** `BugReport` always keeps the editor's last 100 presses and keys in memory. Report in the strip starts a
  recording (drags, scrolling and every thumbnail's place too); Stop saves it all to a text file and shows it in Finder.
- **Why:** the dead-click and lost-keyboard bugs come and go; the user can't make them on demand, and a guess at the cause was wrong before.
- **Rejected:** reading the system log afterwards (needs the time it happened, and says nothing about where views were);
  a one-shot "save the trace" button (the user wanted to record while trying again).

## 2026-11-09 · The window server says who has the keyboard
- **Decision:** `AppPresence.holdsKeyboard` reads the key focus process from the window server (private `SLPSGetKeyFocusProcess`,
  found with `dlsym`; `NSApp.isActive` if it's gone). Focus code goes by it, and resigns key before asking again.
- **Why:** `isKeyWindow` and `isActive` stayed true after the keyboard went to another app, and no AppKit call re-asks while they are.
- **Rejected:** trusting AppKit's flags; `makeKey` alone (a no-op on a window it counts as key); stepping back to menu bar
  only before `makeKey` (same no-op).

## 2026-11-09 · Recent captures: arrows, pointing hand, own tracking areas
- **Decision:** ‹ and › beside the strip open the next newer or older capture (skipping unreadable ones) and scroll it into view.
  Thumbnails show the pointing hand, readable or not, and the closed hand only while pressed. The toolbar drag handle keeps the open hand.
- **Why:** the user wanted a way to move between captures that doesn't depend on hovering thumbnails, and a click cursor, not a drag one.
- **Rejected:** an animated `scrollTo`; it didn't land on the target when steps came quickly.

## 2026-11-09 · Strip and canvas listen only over themselves
- **Decision:** every `DragSourceView` tracks exactly its visible box. The canvas keeps `.inVisibleRect`: it sits in an AppKit
  scroll view, whose clip view bounds `visibleRect` correctly. The self-check asserts neither reaches over the other.
- **Rejected:** moving the strip into its own window or hosting view. The overlap was the tracking areas, not the view tree.

## 2026-11-03 · Project memory instead of OpenSpec
- **Decision:** behavior lives in the README and the self-check; `docs/memory/` keeps only decisions, known issues and critical changes.
- **Why:** the specs restated the README and self-check, and every change needed a propose/apply/archive round.
- **Rejected:** keeping OpenSpec capability specs and per-change deltas.

## 2026-11-03 · One install in /Applications for every account
- **Decision:** `Scripts/install.sh` always installs to `/Applications/Shortty.app`, readable by all accounts (`chmod -R go+rX`).
- **Why:** with a copy per account plus build copies, each profile ran a different copy and the Screen Recording grant never matched the one running.
- **Rejected:** `--profile-only` (`~/Applications`, one copy per account). Removed.

## 2026-11-03 · install.sh unregisters build copies from Launch Services
- **Decision:** after installing, `lsregister -u` every `.build.noindex/Build/Products/*/Shortty.app`.
- **Why:** login items and `open` launched the Release build copy, which has no grant ("Shortty isn't in the list").
- **Rejected:** relying on the `.noindex` folder name. It only hides builds from Spotlight; Launch Services still registers them.

## 2026-11-03 · History size is a setting, trimmed on the next capture
- **Decision:** Settings → Keep, 1–50 captures, default 20. Lowering it removes the oldest extras when the next capture arrives.
- **Why:** an accidental change in the field shouldn't delete captures on the spot.
- **Rejected:** pruning as soon as the value is lowered.

## 2026-11-03 · Area selection picks only what's fully inside, pictures included
- **Decision:** a marquee selects annotations whose bounds lie entirely inside it.
- **Why:** "touching" selection picked far more than intended, so Delete removed things the user didn't mean.
- **Rejected:** touching selection that left pictures out. Pictures had been excluded only to stop marquee-Delete from removing them.

## 2026-11-03 · Unreadable history captures stay until the user deletes them
- **Decision:** a capture whose file can't be read shows a red "!" and an always-visible ×. Clicking it does nothing.
- **Why:** auto-removing on click looked like a dead thumbnail that vanished, and it deleted data without asking.
- **Rejected:** `history.remove(url)` when loading fails.

## 2026-11-03 · Clicks go to the topmost annotation
- **Decision:** a selected box shape (rectangle, picture, blur, spotlight) is grabbed anywhere inside its box only where nothing above it is hit.
- **Why:** a selected big picture swallowed every click on pictures and text placed on top of it, so they looked dead.

## 2026-10-29 · Panel focus handoff on mouse-up
- **Decision:** the focus handoff (regular + inactive → accessory, then make the panel key) runs on mouse-up, not mouse-down.
  Since 2026-11-09 it's `AppPresence.focus(_:)`, which also activates directly instead of waiting for `didBecomeKey`.
- **Why:** switching activation policy mid-press cancels the drag (a text callout's aimed tail).
- **Rejected:** `NSApp.activate()` before showing the panel (a half-granted activation leaves the panel without focus); the mouse-down handoff.

## 2026-10-29 · Strip drags hand over rendered PNGs
- **Decision:** a dragged history capture is a temporary PNG with its edits drawn in. The canvas refuses only the drag handle's own picture, flagged on its `DragSourceView`.
- **Rejected:** handing over the raw capture file (lost the edits); filtering canvas drops by the drag folder's path.

## 2026-10-29 · About tab folded into General
- **Decision:** the icon, name and version head Settings → General; the version links to `releases/tag/v<version>`.
- **Why:** a whole tab for one line.
