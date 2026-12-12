#!/bin/bash
# Fetch the latest version, rebuild and restart PrivaTV.
#   sudo ./deploy/update.sh
set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
git -C "$SRC" pull --ff-only
cmake --build "$SRC/build" -j"$(nproc)"
install -m 755 "$SRC/build/privatv" /usr/local/bin/privatv
systemctl restart privatv.service
echo "PrivaTV atualizada."
