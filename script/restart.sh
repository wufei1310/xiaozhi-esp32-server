#!/usr/bin/env bash
# Restart xiaozhi services: ./script/restart.sh [server|api|web|mysql|redis|all ...]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

mapfile -t keys < <(selected_keys start "$@")
(( ${#keys[@]} )) || exit 1

for key in "${keys[@]}"; do
  unit="$(unit_of "$key")"
  printf '==> restart %-7s (%s)\n' "$key" "$unit"
  systemctl_run restart "$unit"
done

"$SCRIPT_DIR/status.sh" "${keys[@]}"
