#!/usr/bin/env bash
# Builds everything the server needs into dist/notebooks:
#   notebooks_server  (standalone executable, no Dart needed on the server)
#   web/                (the built app)
#   run.sh              (starts the server)
# Copy that folder to the server, e.g.  scp -r dist/notebooks server:~/
#
# Usage: tool/bundle.sh [x64|arm64]   (the server's CPU; default x64,
# arm64 for e.g. a Raspberry Pi)
set -euo pipefail
ARCH="${1:-x64}"
cd "$(dirname "$0")/.."
export PATH="$HOME/flutter/bin:$PATH"

# The app compares its build number with the server's copy (web/build.txt) to
# notice that there is a newer version.
BUILD="$(date -u +%Y%m%d%H%M%S)"
flutter build web --release --no-web-resources-cdn --dart-define=APP_BUILD="$BUILD"
rm -rf dist/notebooks
mkdir -p dist/notebooks
(cd server && dart pub get >/dev/null)
dart compile exe --target-os=linux --target-arch="$ARCH" \
  server/bin/notebooks_server.dart -o dist/notebooks/notebooks_server
cp -r build/web dist/notebooks/web
echo "$BUILD" > dist/notebooks/web/build.txt
cat > dist/notebooks/run.sh <<'RUN'
#!/usr/bin/env bash
# Starts the Notebooks server. Notes are stored in ~/notebooks-data.
# Only this computer can reach port 8780; `tailscale serve` passes on HTTPS
# requests from your tailnet.
# The executable reads the data folder at start; restart it after updating.
cd "$(dirname "$0")"
exec ./notebooks_server --web web --data "$HOME/notebooks-data" --port 8780
RUN
chmod +x dist/notebooks/run.sh
echo "Built dist/notebooks"
