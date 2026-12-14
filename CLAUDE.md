# Notebooks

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
- `lib/editing.dart`: `EditAction` (stroke added / strokes removed with indices / `replace`:
  whole-page before/after snapshot, used for one eraser swipe), `History` (undo/redo),
  `eraseAlong`, `clearPage`. Undo is per notebook, keyed by page id. The eraser is partial
  (2026-12-11), like a real eraser: `Stroke.eraseNear` resamples the stroke and cuts out points
  within reach of the eraser's path (radius + 0.75 × width, the ink's max half-width), leaving
  the rest as new strokes; single-point leftovers are dropped.
  Also the lasso's logic: `strokesInLoop` (whole strokes with at least half their points inside),
  `keepOnPage`, `moveStrokes`.
- `lib/storage.dart`: `NoteStore` saves to IndexedDB through `hive_ce` boxes `notebooks`, `pages`
  and `settings` (JSON strings), plus the lazy box `docs` (attached PDFs as bytes). It also does
  backup export/parse/import (JSON, `"app": "notebooks"`); backups list attached documents but
  don't hold their files (export must stay synchronous for Safari's share sheet).
- Attached documents (2026-12-13, the user's choices): PDFs only, several per notebook, shown in a
  floating viewer beside the pages, read by Claude only (not the local model). `Notebook.docs`
  (`DocRef`: id, name, pages, size) lists them; the file is its own sync record `d/<id>`
  (`{"id", "pdf": base64}`, synced before pages and notebooks). Each page's chat sends the
  documents in `NotebookPage.chatDocs` (JSON `aiDocs`; chips in the chat card; attaching turns it
  on for the page in view). The app sends only ids (`"documents": [{id, name}]`); the server
  reads the PDFs from its own `d` records and puts them first in the conversation with
  `cache_control` (409 if one isn't uploaded yet; `_uploadDocuments` syncs first). Adds
  `aiDocumentInstructions` and the "Grade my work" quick prompt. Limits: 18 MB, 600 pages
  (`lib/documents.dart`). `lib/documents.dart` is the VM-safe interface (`DocumentTools`,
  `PdfFile`); `lib/pdf_web.dart` implements it with pdf.js 6.5 (legacy build, Apache 2.0),
  vendored in `web/pdfjs/` with our bridge `notebooks_pdf.mjs` (pages come back as
  `ImageBitmap` → `ui_web.createImageFromImageBitmap`). `lib/document_panel.dart`:
  `DocumentCard`; it and `AiCard` share `FloatingFrame` (`lib/floating_card.dart`: corner-drag
  resize, plus pinch-resize except in the viewer, `pinchResize: false`). Opened from the app
  bar's document button or More → Documents. The viewer (2026-12-13) is an
  `InteractiveViewer.builder` (1–5×, builds only visible pages, fixed page extent from page 1's
  aspect): pinch zooms, drags pan freely, touch double-tap zooms 2.5× / back to full width, a
  mouse wheel scrolls (Ctrl+wheel zooms). It reports the page in view (`_docPage`, shown as
  "Page x of y"). Each chat picks `DocMode` none / whole / page (`NotebookPage.chatDocMode`, JSON
  `aiDocMode`; older pages: `aiDocPage` → page, ticked `aiDocs` → whole, else none; chips
  "None" / "Whole PDF" (greyed when the AI can't read PDFs) / "Page in viewer"). Page mode (the
  user's request, to save tokens): each question carries the viewer's
  page rendered at ~1.15 MP (`_renderDocPage`, ~1,600 tokens) as `AiTurn.docPage`
  (`AiDocPage`, JSON `doc`), only when it differs from the last page sent; the server labels it
  "Page from <doc>, page N:". Unlike whole PDFs it also goes to the local model. Document pages
  count toward `aiMaxPictures`.
  Layout per notebook (2026-12-13, per device, setting `layout/<notebook id>`, JSON from
  `_layoutJson`): the page zoom (`zoom`; the global `zoom` setting is only the default for
  notebooks without one) and the spot in the window's middle (`view`, `_view`: x in page extents
  from the first page, y as a share of the paper height, so it survives other zooms and window
  sizes; the scroll controllers start there via `_startX`/`_startY`, and their listeners
  (`_viewMoved`) save it a second after scrolling stops), viewer open / document / place / size, each document's exact view (`DocView`:
  top in pages, left share, zoom; `_docView`) and page, and the AI card's page / minimized /
  place / size. Saved a second after it stops changing (checked after every build and on each
  viewer move), on close and when the app is hidden; restored in `initState`; deleted with the
  notebook.
  Testing tip: Chrome automation can't use the file picker; stub
  `HTMLInputElement.prototype.click` to set `files` from a `DataTransfer`.
- `lib/painting.dart`: paper backgrounds and pressure-varying smooth stroke rendering.
- `lib/page_canvas.dart`: one drawable page (`Listener` with raw pointer events, a live layer
  for the stroke in progress, the eraser).
  Lasso (`Tool.lasso`, 2026-12-12): draw a loop, then drag the dashed box (`PageCanvas.lasso`, kept
  in `_lasso` of the screen, cleared by tapping elsewhere, undo/redo, a synced change or picking a
  tool). While dragging, `PageModel.lift` leaves the strokes out of the cached picture and
  `_LiveLayer.lifted` draws them; lifting the pen records one `EditAction.replace`. Touches on the
  box never open the tool menu. Moves stay within one page.
- `lib/latex.dart`: `replaceLatex` (2026-12-12) finds the formulas in an answer, skipping code and
  prices; each `LatexMath` has the LaTeX (`tex`, with environments the typesetter lacks rewritten
  to `aligned`) and one-line Unicode (`plain`: `\frac{x^2}{3}` → x²/3). `parseMarkdown` turns
  them into `MathNode`s.
- `lib/math_view.dart`: `mathSpan` typesets a formula with `flutter_math_fork` (KaTeX fonts are
  bundled), breaking long ones after = + − (`splitLatex`); falls back to `plain` if it can't be parsed.
  `_Baseline` is needed because the package throws in `IntrinsicColumnWidth` tables. Formulas
  aren't selectable; the Copy button copies the raw answer. `aiInstructions` asks for LaTeX.
- `lib/radial_menu.dart`: the tool menu ring (`RadialMenu`, `RadialItem`, `radialHit`:
  buttons clockwise from the top). Added 2026-12-11, replacing the toolbar.
- `lib/notebook_screen.dart`: the tool menu (the user's choices, 2026-12-11): holding the pen
  still for 0.2 s (`PenHold.delay`, within `PenHold.still` = 3 px) opens a ring around it. So
  periods and small digits don't trigger it (2026-12-12), leaving those 3 px rules the menu out
  for the rest of the touch, and within 1.5 s of writing the hold takes 0.5 s (`delayWriting`);
  `PageCanvas` undoes what the touch did (dot, erasing, box) and forwards the rest of the touch
  to `_menuTrack`/`_menuRelease`. Slide onto a button and lift to pick it; lift without moving
  and the menu stays open for tapping; lift far outside, or tap anywhere off the buttons (the middle too), to close. Just the
  buttons float: no disc behind them, no close button. Ring: pen, eraser, lasso, select,
  redo, More, undo, size, color (`_menuItems`, `_MenuView`); More shows extras: AI chat,
  fingers toggle, zoom in / reset / out. Undo, redo and zoom keep the menu open. Color and size
  open `_ColorPanel` / `_SizePanel` in place. The app bar keeps only the title and a button
  showing the current tool, which opens the menu (for mouse use). Double-tapping the page with the
  pen (added 2026-12-11) toggles `_panning`: pen touches move both scroll controllers directly
  (`PenPan`, `_penPan`; the nested scroll views would lock to one axis), and a quick sideways
  swipe flips via `_flipTarget`; `_PanHint`
  shows at the bottom and tapping it stops. `PageCanvas` holds each tap's effect back for
  `DoubleTap.gap` (`_Tap`, dots drawn from `_LiveLayer.pending`) so a double tap leaves no ink;
  taps are ≤ 180 ms, ≤ 14 px apart, ≤ 300 ms between. So writing an i, = or : doesn't trigger it
  (2026-12-12), a tap may move only 4 px (`DoubleTap.still`; 8 while panning) and taps within
  0.7 s of a pen stroke don't count (`DoubleTap.writing`). Picking a tool also stops panning.
  Safari doesn't expose the Pencil's barrel double-tap, so this is tip taps only. The color panel is a wheel
  with a brightness bar and "Recent" colors (setting `colorHistory`, comma-separated ARGB ints,
  saved when the panel closes); the size panel is the line width slider, or with the eraser
  selected the eraser size slider (setting `eraserSize`, radius in page units at 100% zoom,
  4–60, divided by zoom so it stays the same size on screen). Debounced autosave (600 ms, plus on
  app hide). Pages sit side by side in a horizontal `ListView` (inside a vertical scroll view);
  `_PageSnapPhysics` flips one page on a quick swipe (over `_flipVelocity`) while a page fits
  the window (`_flipTarget`). A flip turns one page from the one centered when the drag
  began (`_dragStart`) and centers the new page horizontally (`_pageOffset`; the user asked for
  this 2026-12-13, before it kept the offset). Slow drags and zooms leave the view where it is. The
  strip has half a window of free space on every side (`_endPad`, `_slackY`), so pages can be
  pushed anywhere without bouncing back; the scroll controllers start on page 1 via
  `_StartOffsetController`. There is no add-page button: once
  the last page has strokes, a faded blank page follows it, and when scrolling stops with it in
  the middle of the window it becomes a real page (`_onStripScrollEnd`). "Insert page after" is
  also only allowed after a written page. Zoom (0.5×–3×,
  setting `zoom`): a two-finger pinch zooms live: every move calls `_setZoom` (relayout at the
  new page width, offsets set with `correctPixels`, the point under the fingers kept under them;
  saved on release). A pencil touching down mid-pinch is treated as a palm and restores the
  starting zoom. To stay fast, `PageModel` caches each page's paper and ink as a `ui.Picture`
  (dropped in `changed()`), which `_PagePainter` replays at any size. Layout uses fixed sizes (`_edgePad`,
  `_sideGap`, `_labelHeight`; `itemExtentBuilder` gives every item the same extent). Keep those in
  sync with the layout.
- `lib/home_screen.dart`: notebook shelf, create/edit dialog, backup dialog, the palette
  menu that picks the look.
- `lib/app_theme.dart`: the looks: `UiStyle.classic` (Material, the original),
  `UiStyle.classicDark` (2026-12-12: the same in dark, white paper; `Look.onPaper` keeps the
  selection box visible on it) and
  `UiStyle.terminal` (added 2026-12-11: Discord-like dark grays, green accent, bundled
  monospace font `AdwaitaMono` from `assets/fonts`, square corners). Setting `uiStyle`; also
  copied to `localStorage['notebooksUi']` (`rememberUiStyle`) so the loading screen in
  `web/index.html` matches. Look-specific layout goes through `Look.of(context)` (terminal
  shelf uses `_NotebookRow` cards, titles are paths: `~/notebooks`, `~/notebooks/<name>`, `desk` is the color behind pages). To remove the Terminal
  look: drop it from the enum and `buildTheme`, plus the `Look.of(context).terminal` checks.
- `lib/web_files.dart`: saving the backup file (Web Share API, falling back to a download), the
  file picker, and `navigator.storage.persist()`.
- `web/sw.js`: custom offline service worker (network first with a 3 s timeout, else cache).
- `lib/update.dart`: `UpdateChecker` (2026-12-12). `tool/bundle.sh` gives each build a number
  (`APP_BUILD`, also in `web/build.txt`, which the server's ping reports as `build`); when they
  differ, the shelf shows "Update app", which runs `installUpdate` (`lib/web_files.dart`: refetches
  every saved file past `sw.js` with an `x-update` header, then reloads). Needed because `sw.js`
  serves the old saved copy when the server takes over 3 s to answer.
- `web/flutter_bootstrap.js`: custom bootstrap that deliberately does **not** register Flutter's
  deprecated `flutter_service_worker.js`. That worker unregisters itself and would remove `sw.js`.
- `lib/sync.dart`: `SyncService`, offline-first sync with the server that serves the app
  (`Uri.base`). Each notebook (`n/<id>`) and page (`p/<id>`) is a record with a change time;
  `NoteStore` keeps `[t, deleted, dirty]` per record in the `sync` box, marks it on every local
  save/delete, and keeps deleted records as tombstones. A sync sends dirty records (pages before
  notebooks), then takes newer ones (later change wins). Runs at start, 1.5 s after a change,
  every 30 s and on resume. `remoteChanges` lets an open notebook reload pages/notebook (skipped
  while it has unsaved edits; clears undo). No server (ping isn't `{"app":"notebooks"}`) →
  `SyncState.unavailable` and the cloud icon is hidden.
- `server/`: separate Dart package, no dependencies (`dart:io` only). Serves `--web` and the API
  under `/api/` (ping, manifest, GET/PUT `rec/<kind>/<id>`, 409 if the stored copy is newer,
  POST `ai`),
  storing `<data>/<kind>/<id>.json`. Binds 127.0.0.1 by default; meant for `tailscale serve`.
  `tool/bundle.sh` builds `dist/notebooks` (executable + web + run.sh). `web/sw.js` skips `/api/`.
- `test/editing_test.dart`: unit tests for the model, eraser, undo and backup parsing.
- `test/page_canvas_test.dart`: lasso, holding still, double tap (no ink, toggles), single taps, panning.
- `test/markdown_text_test.dart`: Markdown parsing (math left alone) and rendering.
- `test/latex_test.dart`: formulas typeset, their Unicode form, and text that must not be touched (prices, code).
- `test/ai_test.dart`: selection rendering (PNG size, scaling cap) and the placeholder.
- `test/ai_server_test.dart`: Ask AI end to end through the real server and a stand-in Claude API
  (also standing in for the local model).
- `test/sync_test.dart`: starts the real server (`dart run`) and syncs two stores through it
  (documents too).

## Gotchas

- The app was renamed from "Class Notes" to "Notebooks" on 2026-12-11 (package `notebooks`,
  server `notebooks_server`, ping/backup id `"notebooks"`). Backups saying `"class_notes"` still
  import; `web/index.html` also reads the old `classNotesUi` key; `web/sw.js` deletes caches
  under other names. The hive box names never had the old name, so saved notes were untouched.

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
- Open bug (reported 2026-12-11, existed since v1): while writing on the iPad, every 2–3 s the
  Pencil stops drawing (no ink at all) until it rests for 2–3 s. Not caused by the AI card.
  The user has Scribble on; suspected cause is Scribble claiming Pencil input. Tried: also
  `preventDefault` on `pointerdown`/`pointermove` with `pointerType == 'pen'` in
  `web/index.html`. Next: does turning Scribble off fix it?
- Safari only allows `navigator.share` straight from a tap. Call `saveTextFile` directly from
  `onPressed`, with no `await` before it.
- Saved data belongs to the origin (URL). Moving to a different host loses access to it, so the
  user must move notes with a backup file.

## Status (2026-12-11)

v1 is done. It was tested in desktop Chrome with a mouse: create notebook, draw, colors and widths,
eraser, undo, persistence across reload. **Not yet tested on a real iPad or with Apple Pencil**
(pressure, palm rejection, share sheet, Add to Home Screen).

The user chose: all four paper styles; pen (colors and widths) + stroke eraser + undo/redo;
backup as an export/import file. Deferred: highlighter, PDF export.

## Next steps

1. Test on the iPad. Plain http over the LAN works for drawing, but the share sheet and offline
   use need HTTPS.
2. Self-hosted on the user's own server over Tailscale (deployed and working 2026-12-11; host
   details are in Claude's local project memory, not in this public repo). Built with
   `tool/bundle.sh arm64`, run by a systemd user service with linger, shared with HTTPS by
   `tailscale serve --bg 8780`. Update: rebuild, `rsync -a --delete dist/notebooks/
   <server>:~/notebooks/` (scp fails: the running executable can't be overwritten), then
   `systemctl --user restart notebooks`. Ask before running anything on the server.
3. Added 2026-12-11 and tested in desktop Chrome (with synthetic touch events for swipe and
   pinch): zoom, horizontal page swiping, the one-row toolbar. Not yet tested on the iPad.
   Testing tip: synthetic `PointerEvent`s on `flutter-view` need clientX/Y multiplied by
   `devicePixelRatio`. Use http://127.0.0.1:8765 to test with storage separate from localhost.
4. Possible features: highlighter, PDF export.
5. Ask AI about a selected area (e.g. next step of an integral). Built 2026-12-11: the select tool
   (`Tool.select`, dashed box, a hint (`_SelectHint`) until something is selected, then a coral
   `_AskAiBadge` on the box's top-left corner, placed by `PageCanvas.selectionBadge` outside the
   canvas `Listener` so tapping it doesn't start a new selection; it's a sparkle icon, not the
   trademarked Claude logo, which the user can swap in as an asset), `renderSelection` (ink on
   white, no paper lines, ≤1568 px long edge, up to 4× upscale), and in `lib/ai.dart` the
   `AiHelper` interface, `AiRequest` and the `aiInstructions` system
   prompt (allows light Markdown, asks for math in LaTeX, and
   tells the AI to ask the student to type out or rewrite handwriting it can't read). Replies are
   shown by `lib/markdown_text.dart` (2026-12-12: the `markdown` package parses, our widgets
   render; `parseMarkdown` is stricter than standard so `2*x*y` and lines starting with `+`
   survive). Working alongside the AI
   (2026-12-11, the user's choices): `lib/ai_panel.dart` is a floating card (`AiCard`; header
   drag moves it, a two-finger pinch on it or the corner grip resizes it; fixed size kept in
   `_chatSize`, min 320 × 240; minimizes to `AiBubble`, which shows a spinner / unread dot), placed by
   `_aiOverlay` outside the page `Listener` so touching it never draws. One conversation per page
   (`AiChat`, kept in `_chats` while the notebook is open), stored in `NotebookPage.chat`
   (`AiTurn`s, JSON key `ai`, user turns may carry a base64 PNG), so it saves and syncs with the
   page. Tapping the badge attaches the selection to the next question, opens the card and
   returns to the pen; selecting again shows the AI new work (each picture goes with its
   question; at most `aiMaxPictures` = 8 newest are sent). The toolbar ✦ button opens the card
   for the page in view. Claude is connected through
   the server: `lib/ai_server.dart` (`ServerAiHelper`: pings for `"ai": true`, POSTs
   `/api/ai`; falls back to `PlaceholderAiHelper` when not served by the Notebooks server)
   and `server/bin/ai.dart` (`ClaudeProxy`: raw HTTP to the Messages API,
   `claude-sonnet-5-5` at effort `medium` (`aiModel`/`aiEffort`; the user is trying it for accuracy
   since 2026-12-12, before that `claude-opus-5-5` at `high`), adaptive thinking, `fallbacks: "default"` with beta
   `server-side-fallback-2026-07-01`, refusal / max_tokens / error handling, 2 retries on
   429/5xx). The key comes from `ANTHROPIC_API_KEY` or `~/.config/notebooks/anthropic-key`
   (`--ai-key-file`), read per request. `--anthropic-url` exists only for
   `test/ai_server_test.dart`, which runs the real server against a stand-in API. The user
   tried the first version (pop-up panel) on an integral with a real key: it worked well. The
   floating card was tested in desktop Chrome only.
6. Experimental local model for Ask AI (2026-12-12): `server/bin/local_model.dart` (`LocalModel`)
   posts to a llama.cpp server's `/v1/chat/completions`. Set up by
   `~/.config/notebooks/local-model.json` on the server (`url`, `model`, `name`; host details
   stay out of this public repo); ping then carries `"local": <name>` and the app sends
   `"model": "local"` to `/api/ai`. Picked in the chat card's ⋮ menu (`AiHelper.models`/`model`,
   setting `aiModel`, per device; the local model's name is remembered in `aiLocalName`, so a failed
   ping doesn't drop it from the menu); `AiTurn.by` records who answered. Never falls back to Claude
   (cost, privacy). Thinking stays on: without it the answers were less accurate. Sends only
   the 3 newest pictures (its context was 22k tokens) and allows 9 minutes; `_askLocal` sends a
   space every 10 s so the browser doesn't drop the silent connection. Answers carry `stats`
   (2026-12-12; llama.cpp's `timings`/`usage` plus total time) → `AiStats`, saved in the turn (`st`)
   and shown by `_AnsweredBy` above the answer, details on tap. Claude's answers have none.
   Context meter (2026-12-13): the server adds `ctx` (the model's context size: `"context"` in
   `local-model.json`, else llama.cpp's `/props` `default_generation_settings.n_ctx`, tried as
   `props?model=<id>` then llama-swap's `upstream/<id>/props`) → `AiStats.contextTokens`. The chat
   card's header shows `_ContextMeter`, a ring with the percentage inside (the last answer's
   prompt tokens, which cover the whole conversation, plus its output minus the thinking share,
   since thinking isn't sent back; / context; orange from 70%, red from 90%; tap for the numbers) when that answer came from the AI now chosen.
   Before any answer it shows 0 ("–" if only older answers without `ctx`), using
   `AiHelper.contextTokens`: ping's `localContext` (the server asks `/props` in the background at
   most every 5 min, so ping never waits) or the last answer's, remembered in setting
   `aiLocalContext`.
