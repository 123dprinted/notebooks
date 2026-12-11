# Class Notes

A Flutter **web** app (installable web app) that replaces paper spiral notebooks: one notebook per
class, handwritten with Apple Pencil on an iPad. The user develops on Linux (Fedora) with no Mac,
so the iPad gets it as a web app via Safari → Share → "Add to Home Screen", not as a native iOS app.
It's for the user's own use; nothing is published to an app store.

## Commands

Flutter is installed at `~/flutter` and is **not on PATH**. Prefix commands:

```bash
export PATH="$HOME/flutter/bin:$PATH"
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn   # output: build/web
python3 -m http.server 8765 --bind 0.0.0.0 --directory build/web   # serve for testing
```

- `--no-web-resources-cdn` is required: it serves CanvasKit from our own origin so `web/sw.js`
  can cache it for offline use.
- Tests run on the Dart VM, so they must not import `lib/web_files.dart` (it uses `package:web`).

## Layout

- `lib/models.dart`: `Stroke` (flat x,y,pressure list in page coordinates), `NotebookPage`,
  `Notebook`, `PaperStyle`. Pages use a fixed 1000 × 1294 coordinate space (US Letter ratio).
- `lib/editing.dart`: `EditAction` (stroke added / strokes erased, with indices), `History`
  (undo/redo), `eraseAlong`, `clearPage`. Undo is per notebook, keyed by page id.
- `lib/storage.dart`: `NoteStore` saves to IndexedDB through `hive_ce` boxes `notebooks`, `pages`
  and `settings` (JSON strings). It also does backup export/parse/import (JSON, `"app": "class_notes"`).
- `lib/painting.dart`: paper backgrounds and pressure-varying smooth stroke rendering.
- `lib/page_canvas.dart`: one drawable page (`Listener` with raw pointer events, a live layer
  for the stroke in progress, the eraser).
- `lib/notebook_screen.dart`: one-row toolbar in the app bar (pen, eraser, color wheel menu
  with brightness bar and "Recent" colors (setting `colorHistory`, comma-separated ARGB ints, saved
  when the menu closes), width slider menu, fingers toggle, zoom −/%/+, undo/redo), debounced autosave (600 ms, plus on
  app hide). Pages sit side by side in a horizontal `ListView` (inside a vertical scroll view);
  `_PageSnapPhysics` flips one page on a quick swipe (over `_flipVelocity`) while a page fits
  the window (`_flipTarget`). A flip moves exactly one page from where the drag began
  (`_dragStart`), so it never re-centers. Slow drags and zooms leave the view where it is. The
  strip has half a window of free space on every side (`_endPad`, `_slackY`), so pages can be
  pushed anywhere without bouncing back; the scroll controllers start on page 1 via
  `_StartOffsetController`. There is no add-page button: once
  the last page has strokes, a faded blank page follows it, and when scrolling stops with it in
  the middle of the window it becomes a real page (`_onStripScrollEnd`). "Insert page after" is
  also only allowed after a written page. Zoom (0.5×–3×,
  setting `zoom`): two-finger pinch previews with a `Transform`, then on release relays out at the
  new page width and sets offsets with `correctPixels`, using fixed sizes (`_edgePad`,
  `_sideGap`, `_labelHeight`; `itemExtentBuilder` gives every item the same extent). Keep those in
  sync with the layout.
- `lib/home_screen.dart`: notebook shelf, create/edit dialog, backup dialog.
- `lib/web_files.dart`: saving the backup file (Web Share API, falling back to a download), the
  file picker, and `navigator.storage.persist()`.
- `web/sw.js`: custom offline service worker (network first with a 3 s timeout, else cache).
- `web/flutter_bootstrap.js`: custom bootstrap that deliberately does **not** register Flutter's
  deprecated `flutter_service_worker.js`. That worker unregisters itself and would remove `sw.js`.
- `test/editing_test.dart`: unit tests for the model, eraser, undo and backup parsing.

## Gotchas

- Material is imported as `package:material_ui/material_ui.dart` (this Flutter version split it
  out), not `package:flutter/material.dart`.
- On the web, `1 << 32` is `0` (JS bit operations are 32-bit). This once broke `newId()`.
- Input: stylus and mouse draw; touch scrolls unless the "fingers draw" toggle is on.
  `_NotebookScrollBehavior.dragDevices` excludes the stylus. While the pen is down, the list
  switches to `NeverScrollableScrollPhysics` (palm rejection).
- Fast Pencil writing (e.g. the second stroke of an X) was being dropped on the iPad.
  `web/index.html` calls `preventDefault` on Pencil touch events (`touchType == 'stylus'`) so
  Safari's double-tap/Scribble/selection gestures can't swallow strokes (2026-12-11, not yet
  confirmed on the iPad). `PageCanvas._down` also starts a new pencil stroke if the previous
  one's lift never arrived.
- Safari only allows `navigator.share` straight from a tap. Call `saveTextFile` directly from
  `onPressed`, with no `await` before it.
- Saved data belongs to the origin (URL). Moving to a different host loses access to it, so the
  user must move notes with a backup file.

## Status (2026-12-11)

v1 is done. It was tested in desktop Chrome with a mouse: create notebook, draw, colors and widths,
eraser, undo, persistence across reload. **Not yet tested on a real iPad or with Apple Pencil**
(pressure, palm rejection, share sheet, Add to Home Screen).

The user chose: all four paper styles; pen (colors and widths) + stroke eraser + undo/redo;
backup as an export/import file. Deferred: highlighter, lasso select, PDF export.

## Next steps

1. Test on the iPad. Plain http over the LAN works for drawing, but the share sheet and offline
   use need HTTPS.
2. Permanent HTTPS hosting. The code is on GitHub (public): https://github.com/123dprinted/class-notes
   (branch `main`; this repo's commit email is the GitHub noreply address, set in local git
   config). GitHub Pages is the likely host; ask before enabling it or publishing.
3. Added 2026-12-11 and tested in desktop Chrome (with synthetic touch events for swipe and
   pinch): zoom, horizontal page swiping, the one-row toolbar. Not yet tested on the iPad.
   Testing tip: synthetic `PointerEvent`s on `flutter-view` need clientX/Y multiplied by
   `devicePixelRatio`. Use http://127.0.0.1:8765 to test with storage separate from localhost.
4. Possible features: highlighter, lasso select, PDF export.
5. Parked idea: select an area and ask an AI for help (e.g. next step of an integral). Options
   discussed: Claude API direct from the browser (user's key stored on the device, header
   `anthropic-dangerous-direct-browser-access`), or the user's own llama.cpp server with a vision
   model (best guess: Qwen3.8-27B Q5_K_S with its mmproj file). Test on real handwriting first.
