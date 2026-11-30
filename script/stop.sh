#!/usr/bin/env bash
# Stop xiaozhi services: ./script/stop.sh [server|api|web|mysql|redis|all ...]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

mapfile -t keys < <(selected_keys stop "$@")
(( ${#keys[@]} )) || exit 1

for key in "${keys[@]}"; do
  unit="$(unit_of "$key")"
  printf '==> stop  %-7s (%s)\n' "$key" "$unit"
  systemctl_run stop "$unit"
done

"$SCRIPT_DIR/status.sh" "${keys[@]}"
