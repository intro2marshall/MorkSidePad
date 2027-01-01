#!/bin/zsh
# Compatibility entry point. The default is isolated development signing.
set -euo pipefail
exec /bin/zsh "${0:A:h}/../scripts/build.zsh" "$@"
