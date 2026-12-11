# Class Notes

A handwritten notebook app for iPad and Apple Pencil, one notebook per class, built with Flutter
for the web. It installs on the iPad as a home-screen web app (Safari → Share → Add to Home
Screen) and works offline.

> **Disclaimer:** this project was made entirely by AI. All of its code and documentation were
> written by Claude (Anthropic's AI model) through Claude Code, directed by the repository owner.
> It has not been reviewed line by line by a human developer, so use it at your own risk.

## Features

- Notebooks with college-ruled, grid, dot-grid or blank paper
- Pressure-sensitive pen with a color wheel, recent colors and a width slider
- Stroke eraser, undo and redo
- Pages side by side: swipe to turn pages; swiping past a written last page adds a new one
- Pinch to zoom (50%–300%) and pan freely
- Palm rejection: while the Pencil is down, a resting hand can't scroll or zoom
- Notes are saved on the device (IndexedDB); backup export and import as a file

## Build and run

Requires Flutter (the project's `CLAUDE.md` lists the exact commands).

```bash
flutter test
flutter build web --release --no-web-resources-cdn
python3 -m http.server 8765 --directory build/web
```

`--no-web-resources-cdn` serves CanvasKit from the app's own origin, so the service worker
(`web/sw.js`) can cache everything for offline use.

Notes are stored per web address (origin), so moving the app to a different address means
moving notes with a backup file.
