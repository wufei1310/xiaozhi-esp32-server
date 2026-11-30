#!/usr/bin/env bash
# Show xiaozhi service status: ./script/status.sh [server|api|web|mysql|redis|all ...]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

mapfile -t keys < <(selected_keys status "$@")
(( ${#keys[@]} )) || exit 1

printf '%-7s %-24s %-10s %-10s %s\n' "SERVICE" "UNIT" "ACTIVE" "ENABLED" "PORTS"
printf '%-7s %-24s %-10s %-10s %s\n' "-------" "------------------------" "----------" "----------" "----------"

for key in "${keys[@]}"; do
  unit="$(unit_of "$key")"
  active="$(systemctl is-active "$unit" 2>/dev/null || true)"
  enabled="$(systemctl is-enabled "$unit" 2>/dev/null || true)"
  printf '%-7s %-24s %-10s %-10s %s\n' "$key" "$unit" "${active:-unknown}" "${enabled:-unknown}" "${PORTS[$key]}"
done

printf '\nEndpoints:\n'
printf '  console   http://%s:8001\n' "$(primary_ip)"
printf '  api docs  http://%s:8002/xiaozhi/doc.html\n' "$(primary_ip)"
printf '  ota       http://%s:8002/xiaozhi/ota/\n' "$(primary_ip)"
printf '  websocket ws://%s:18000/xiaozhi/v1/\n' "$(primary_ip)"
