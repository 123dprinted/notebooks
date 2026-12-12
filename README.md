# Notebooks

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
- Lasso: draw a loop around writing and drag it to another place on the page
- Pages side by side: swipe to turn pages; swiping past a written last page adds a new one
- Pinch to zoom (50%–300%) and pan freely
- Palm rejection: while the Pencil is down, a resting hand can't scroll or zoom
- Notes are saved on the device (IndexedDB); backup export and import as a file
- Optional sync through your own server (below): notes on every device, still works offline
- Three looks, switched from the palette button: Classic, Classic dark, and a dark Terminal look
- Ask Claude about part of a page (next step, check my work, hint, explain) in a floating chat
  that stays open while you write; each page keeps its own conversation, saved and synced, and
  you select again whenever Claude should see your new work (see [Ask AI](#ask-ai-claude))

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
   for an ARM server such as a Raspberry Pi). It creates `dist/notebooks` with a standalone
   `notebooks_server` executable (no Dart needed on the server), the built app and `run.sh`.
2. Copy it to the server: `scp -r dist/notebooks server:~/`
3. On the server, keep `~/notebooks/run.sh` running: in a `screen` session, or as a systemd
   user service (`ExecStart=%h/notebooks/run.sh`, `Restart=on-failure`, plus
   `loginctl enable-linger` so it runs without being logged in). Notes are stored in
   `~/notebooks-data`.
4. Share it on your tailnet with HTTPS: `sudo tailscale serve --bg 8780`. It prints the address,
   like `https://server.your-tailnet.ts.net`. (The first time, Tailscale may ask you to enable
   HTTPS certificates for the tailnet in its admin console.)
5. On the iPad, open that address in Safari and add it to the home screen. Notes in an earlier
   copy of the app (at another address) don't move by themselves: export a backup there and
   import it here, and sync uploads it.

To update, build again, copy with `rsync -a --delete dist/notebooks/ server:~/notebooks/`
(plain `scp` fails while the server is running, because it can't overwrite the running program),
then restart `run.sh`; the data folder is kept. Back up
`~/notebooks-data` like any other folder.

## Ask AI (Claude)

Select an area of a page with the select tool, tap the badge on its corner, and ask Claude about
it in the floating card. Keep writing with the card open (drag it aside or minimize it to a
bubble); when you want help again, select your new work and ask. Each page keeps its own
conversation, saved and synced with the page. The app sends a picture of the selection (ink on white) to its own server, which passes it to
the [Claude API](https://platform.claude.com) and sends the answer back. The API key stays on the
server and never reaches the iPad. Answers come from Claude Sonnet 5.5. If its safety checks decline
a question, the API retries it on a fallback model that Anthropic picks (the
`server-side-fallback` beta). API use is billed to your Anthropic account.

To turn it on, create an API key in the [Claude Console](https://platform.claude.com) and save it
on the server, in a file only you can read:

```bash
mkdir -p ~/.config/notebooks
( umask 077; cat > ~/.config/notebooks/anthropic-key )   # paste the key, Enter, then Ctrl+D
```

The server reads the file for every question, so no restart is needed (the `ANTHROPIC_API_KEY`
environment variable works too and takes precedence; `--ai-key-file` picks another file). Without
a key, the panel says Claude isn't set up. Served from anywhere other than the Notebooks server,
the panel only shows what it would have sent.

### Local model (experimental)

Questions can go to a model on one of your own computers instead of Claude: a
[llama.cpp](https://github.com/ggml-org/llama.cpp) server (or another with the OpenAI chat
completions API) whose model can read images. Tell the Notebooks server about it in
`~/.config/notebooks/local-model.json` (`--local-model-file` picks another file):

```json
{"url": "http://my-computer:8080", "model": "the-model-id", "name": "Qwen"}
```

Reload the app, then pick it in the chat card's ⋮ menu. Each device remembers its own choice, and
every answer says which AI wrote it, how long it took and its speed in tokens per second (tap that
line for details). If the local model can't be reached the app says so; it never
asks Claude instead.
