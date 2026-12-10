#!/usr/bin/env bash
# Run the whole installation: pre-flight -> operator -> SPIRE -> demo app -> verify.
# Output is also written to logs/install-<timestamp>.log
# Usage: install-all.sh [-y] [--dry-run]
#   --dry-run only validates step 1 (later steps need the CRDs that step 1 installs)
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DIR/../logs"
LOG="$DIR/../logs/install-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1
echo "log: $LOG"

bash "$DIR/00-preflight.sh"
if [[ " $* " == *" --dry-run "* ]]; then
  bash "$DIR/01-install-operator.sh" "$@"
  echo "dry-run: steps 2-3 can only be validated after step 1 is really applied"
  exit 0
fi
bash "$DIR/01-install-operator.sh" "$@"
bash "$DIR/02-deploy-spire.sh" "$@"
bash "$DIR/03-deploy-demo-app.sh" "$@"
bash "$DIR/04-verify.sh"
