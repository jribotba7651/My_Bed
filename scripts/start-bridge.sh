#!/usr/bin/env bash
# Runs the bed service on the always-on Mac mini. First run creates the config and a random key.
#   ./scripts/start-bridge.sh          real bed, over this Mac's Bluetooth
#   ./scripts/start-bridge.sh --mock   pretend bed, nothing moves
# Run it from Terminal (not launchd or SSH): macOS gives the Bluetooth permission to Terminal.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/bridge"

if ! command -v node >/dev/null 2>&1 || ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 22 ? 0 : 1)'; then
  echo "Node.js 22 or newer is needed. Install it with: brew install node"
  exit 1
fi

if [[ ! -f .env ]]; then
  KEY="$(node -p 'require("crypto").randomBytes(9).toString("hex")')"
  sed "s/^API_TOKEN=.*/API_TOKEN=$KEY/" .env.example > .env
  chmod 600 .env
fi

npm ci --no-fund --no-audit
npm run --silent build

[[ "${1:-}" == "--mock" ]] && export TRANSPORT=mock

PORT="$(sed -n 's/^PORT=//p' .env)"
HOST="$(scutil --get LocalHostName 2>/dev/null || hostname)"
echo
echo "En el iPhone, pestaña Ajustes > Mac mini:"
echo "  Dirección: http://$HOST.local:${PORT:-8080}"
echo "  Clave:     $(sed -n 's/^API_TOKEN=//p' .env)"
[[ "${TRANSPORT:-}" == "mock" ]] && echo "  (modo de prueba: la cama no se mueve)"
echo
echo "Deja esta ventana abierta. Control+C lo apaga."
echo

# caffeinate keeps the Mac awake while the service runs.
if command -v caffeinate >/dev/null 2>&1; then exec caffeinate -is npm start; else exec npm start; fi
