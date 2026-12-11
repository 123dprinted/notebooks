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
- Eraser that erases only what it touches, with a size slider; undo and redo
- Pages side by side: swipe to turn pages; swiping past a written last page adds a new one
- Pinch to zoom (50%–300%) and pan freely
- Palm rejection: while the Pencil is down, a resting hand can't scroll or zoom
- Notes are saved on the device (IndexedDB); backup export and import as a file
- Optional sync through your own server (below): notes on every device, still works offline
- Two looks, switched from the palette button: Classic, and a dark Terminal look
- Select an area and ask an AI about it (the panel and selection work; no AI is connected yet)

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
moving notes with a backup file (or letting sync move them, below).

## Self-hosting with sync

`server/` is a small Dart program with no dependencies. It serves the app and stores every
notebook and page as a JSON file, so all devices that open the app from it share the same notes.
Each device keeps working offline and sends its changes when the server is reachable again; when
two devices change the same page, the later change wins. Served from anywhere else (for example
the `http.server` command above), the app simply keeps notes on the device.

The server has no login, so don't expose it to the internet. It listens on `127.0.0.1` only; the
intended setup is [Tailscale](https://tailscale.com), which gives it HTTPS (needed for offline use
and the share sheet) and limits access to your own devices.

1. Build the bundle on your development machine: `tool/bundle.sh` (or `tool/bundle.sh arm64`
   for an ARM server such as a Raspberry Pi). It creates `dist/class-notes` with a standalone
   `class_notes_server` executable (no Dart needed on the server), the built app and `run.sh`.
2. Copy it to the server: `scp -r dist/class-notes server:~/`
3. On the server, keep `~/class-notes/run.sh` running: in a `screen` session, or as a systemd
   user service (`ExecStart=%h/class-notes/run.sh`, `Restart=on-failure`, plus
   `loginctl enable-linger` so it runs without being logged in). Notes are stored in
   `~/class-notes-data`.
4. Share it on your tailnet with HTTPS: `sudo tailscale serve --bg 8780`. It prints the address,
   like `https://server.your-tailnet.ts.net`. (The first time, Tailscale may ask you to enable
   HTTPS certificates for the tailnet in its admin console.)
5. On the iPad, open that address in Safari and add it to the home screen. Notes in an earlier
   copy of the app (at another address) don't move by themselves: export a backup there and
   import it here, and sync uploads it.

To update, build again, copy with `rsync -a --delete dist/class-notes/ server:~/class-notes/`
(plain `scp` fails while the server is running, because it can't overwrite the running program),
then restart `run.sh`; the data folder is kept. Back up
`~/class-notes-data` like any other folder.
