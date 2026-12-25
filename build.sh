#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ "${1:-}" == "--install" ]]; then
    exec "$DIR/../notch-kit/Scripts/notch-plugin" install "$DIR" --require-signing
fi
exec "$DIR/../notch-kit/Scripts/notch-plugin" build "$DIR"
