#!/usr/bin/env bash
# Mirror this working tree to the laptop for building/deploying (Mac -> laptop).
set -euo pipefail
cd "$(dirname "$0")/.."
rsync -a --delete --exclude .git --exclude target --exclude /build ./ hplaptop:src/better-quickintosh/
