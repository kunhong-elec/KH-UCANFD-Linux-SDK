#!/usr/bin/env bash
# Keep verbose build and boot diagnostics on the runner. For local debugging
# run the corresponding script directly with the job environment.
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
case "$1" in
  build)  script=build-vendor-module.sh; label="Driver build" ;;
  driver) script=vendor-vm.sh; label="Driver compatibility" ;;
  arch)   script=arch-vm.sh; label="Standard and DKMS installation" ;;
  *) exit 2 ;;
esac

log=$(mktemp "$RUNNER_TEMP/check-XXXXXX")
trap 'rm -f "$log"' EXIT
if bash "$scripts/$script" >"$log" 2>&1; then
  echo "$label passed."
else
  status=$?
  if [[ $1 == arch ]]; then
    # Only emit fixed phase names, never the raw console text.
    if grep -Fxq 'Testing dkms installation' "$log"; then
      label="DKMS installation check"
    elif grep -Fxq 'Testing standard installation' "$log"; then
      label="Standard installation check"
    else
      label="Arch Linux preparation"
    fi
  fi
  echo "::error::$label failed (exit $status)."
  exit "$status"
fi
