#!/usr/bin/env bash
# Shared helpers for xiaozhi service scripts.
# Sourced by start.sh / stop.sh / restart.sh / status.sh / logs.sh.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Short name -> systemd unit.
declare -A UNITS=(
  [server]=xiaozhi-server
  [api]=xiaozhi-manager-api
  [web]=xiaozhi-manager-web
  [mysql]=mysql
  [redis]=redis-server
)

# Applications managed by start/stop/restart (infra is systemd-managed, not touched).
APP_ORDER=(api web server)
STOP_ORDER=(server web api)
# status/logs may inspect everything.
ALL_ORDER=(mysql redis server api web)
# Kept as an alias for callers that still use START_ORDER.
START_ORDER=("${APP_ORDER[@]}")

declare -A PORTS=(
  [server]="18000,18003"
  [api]="8002"
  [web]="8001"
  [mysql]="3306"
  [redis]="6379"
)

if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
  SUDO=()
else
  SUDO=(sudo)
fi

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

usage_services() {
  printf 'start/stop/restart: server api web all\n'
  printf 'status/logs:        server api web mysql redis all\n'
}

# Print selected service keys in the order appropriate for the action.
# Usage: selected_keys <start|stop|status|logs> [service...]
selected_keys() {
  local mode="$1"
  shift

  local -a order
  case "$mode" in
    start|restart) order=("${APP_ORDER[@]}") ;;
    stop)          order=("${STOP_ORDER[@]}") ;;
    status|logs)   order=("${ALL_ORDER[@]}") ;;
    *)             die "internal error: unknown mode '$mode'" ;;
  esac

  local -a requested=("$@")
  if (( ${#requested[@]} == 0 )); then
    printf '%s\n' "${order[@]}"
    return
  fi

  local key
  declare -A wanted=()
  for key in "${requested[@]}"; do
    case "$key" in
      all)
        for key in "${order[@]}"; do wanted[$key]=1; done
        ;;
      server|api|web)
        wanted[$key]=1
        ;;
      mysql|redis)
        case "$mode" in
          status|logs) wanted[$key]=1 ;;
          *) die "mysql/redis 是系统级中间件，不由启停脚本管理；仅在 status/logs 中可用" ;;
        esac
        ;;
      *)
        die "unknown service '$key' ($(usage_services))"
        ;;
    esac
  done

  for key in "${order[@]}"; do
    [[ -n "${wanted[$key]:-}" ]] && printf '%s\n' "$key"
  done
}

unit_of() {
  local key="$1"
  [[ -n "${UNITS[$key]:-}" ]] || die "unknown service '$key'"
  printf '%s' "${UNITS[$key]}"
}

primary_ip() {
  ip route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i=="src") { print $(i+1); exit }}'
}

# Run systemctl with sudo when needed.
systemctl_run() {
  "${SUDO[@]}" systemctl "$@"
}
