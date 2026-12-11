#!/usr/bin/env bash
# Builds everything the server needs into dist/class-notes:
#   class_notes_server  (standalone executable, no Dart needed on the server)
#   web/                (the built app)
#   run.sh              (starts the server)
# Copy that folder to the server, e.g.  scp -r dist/class-notes server:~/
#
# Usage: tool/bundle.sh [x64|arm64]   (the server's CPU; default x64,
# arm64 for e.g. a Raspberry Pi)
set -euo pipefail
ARCH="${1:-x64}"
cd "$(dirname "$0")/.."
export PATH="$HOME/flutter/bin:$PATH"

flutter build web --release --no-web-resources-cdn
rm -rf dist/class-notes
mkdir -p dist/class-notes
(cd server && dart pub get >/dev/null)
dart compile exe --target-os=linux --target-arch="$ARCH" \
  server/bin/class_notes_server.dart -o dist/class-notes/class_notes_server
cp -r build/web dist/class-notes/web
cat > dist/class-notes/run.sh <<'RUN'
#!/usr/bin/env bash
# Starts the Class Notes server. Notes are stored in ~/class-notes-data.
# Only this computer can reach port 8780; `tailscale serve` passes on HTTPS
# requests from your tailnet.
# The executable reads the data folder at start; restart it after updating.
cd "$(dirname "$0")"
exec ./class_notes_server --web web --data "$HOME/class-notes-data" --port 8780
RUN
chmod +x dist/class-notes/run.sh
echo "Built dist/class-notes"
