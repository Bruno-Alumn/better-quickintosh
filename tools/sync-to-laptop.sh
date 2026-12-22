#!/usr/bin/env bash
# Mirror this working tree to the laptop for building/deploying (Mac -> laptop).
set -euo pipefail
cd "$(dirname "$0")/.."
rsync -a --delete --exclude .git --exclude target --exclude /build \
    --exclude __pycache__ --exclude '*.pyc' --exclude .DS_Store ./ hplaptop:src/better-quickintosh/
