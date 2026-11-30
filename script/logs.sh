#!/usr/bin/env bash
# Follow xiaozhi service logs.
# Usage: ./script/logs.sh [python|java|web|server|api|mysql|redis|app|all ...]
#                        [-n LINES] [--since TIME] [--grep REGEX] [--errors]
#                        [--merged] [--no-follow]
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage:
  ./script/logs.sh [services...] [options]
  ./script/logs.sh                 # show this help

Services:
  python, py, server    Python WS server (xiaozhi-server)
  java, api             manager-api (xiaozhi-manager-api)
  web, vue              Vue dev server (xiaozhi-manager-web)
  app                   python + java + web
  infra                 mysql + redis
  all                   all five services

Options:
  -n, --lines N         lines per service (default 100)
  --since TIME          journal time range, e.g. '10 min ago'
  --grep REGEX          filter log lines (grep -E)
  --errors              only ERROR/WARN/Traceback/Exception/CRITICAL/FATAL
  --merged              merge services chronologically (default: per-service blocks)
  -f, --follow          follow logs (default)
  --no-follow           print and exit
  --python              shorthand for 'python'
  --java                shorthand for 'java'
  -h, --help            show this help

Examples:
  ./script/logs.sh python
  ./script/logs.sh java -n 200 --no-follow
  ./script/logs.sh app --grep '识别文本|大模型'
  ./script/logs.sh app --errors
  ./script/logs.sh all --since '10 min ago'
  ./script/logs.sh all --merged -n 200 --no-follow
EOF
}

if (( $# == 0 )); then
  usage
  exit 0
fi

lines=100
since=""
follow=1
merged=0
filter=""
services=()

while (( $# > 0 )); do
  case "$1" in
    -n|--lines)
      [[ $# -ge 2 ]] || die "$1 requires a value"
      lines="$2"
      shift 2
      ;;
    --since)
      [[ $# -ge 2 ]] || die "$1 requires a value"
      since="$2"
      shift 2
      ;;
    --grep)
      [[ $# -ge 2 ]] || die "$1 requires a value"
      filter="$2"
      shift 2
      ;;
    --errors)
      filter="${filter:+$filter|}(ERROR|WARN|Traceback|Exception|CRITICAL|FATAL)"
      shift
      ;;
    -f|--follow)
      follow=1
      shift
      ;;
    --no-follow)
      follow=0
      shift
      ;;
    --merged)
      merged=1
      shift
      ;;
    --python)
      services+=("server")
      shift
      ;;
    --java)
      services+=("api")
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      die "unknown option '$1'"
      ;;
    *)
      services+=("$1")
      shift
      ;;
  esac
done

# Friendly aliases for log viewing.
normalized=()
for svc in "${services[@]}"; do
  case "$svc" in
    python|py)     normalized+=("server") ;;
    java)          normalized+=("api") ;;
    vue|frontend)  normalized+=("web") ;;
    app)           normalized+=("server" "api" "web") ;;
    infra)         normalized+=("mysql" "redis") ;;
    *)             normalized+=("$svc") ;;
  esac
done

mapfile -t keys < <(selected_keys logs "${normalized[@]}")
(( ${#keys[@]} )) || exit 1

grep_logs() {
  if [[ -n "$filter" ]]; then
    grep --line-buffered -aE "$filter" || true
  else
    cat
  fi
}

if (( ${#keys[@]} == 1 || merged )); then
  args=()
  for key in "${keys[@]}"; do
    args+=(-u "$(unit_of "$key")")
  done
  [[ -n "$since" ]] && args+=(--since "$since")
  args+=(-n "$lines" --no-pager)
  (( follow )) && args+=(-f)

  if [[ -n "$filter" ]]; then
    "${SUDO[@]}" journalctl "${args[@]}" | grep_logs
  else
    exec "${SUDO[@]}" journalctl "${args[@]}"
  fi
else
  # Multiple services: show a per-service tail first, then follow the merged stream.
  for key in "${keys[@]}"; do
    unit="$(unit_of "$key")"
    printf '\n===== %s (%s) =====\n' "$key" "$unit"
    args=(-u "$unit" -n "$lines" --no-pager)
    [[ -n "$since" ]] && args+=(--since "$since")
    { "${SUDO[@]}" journalctl "${args[@]}" 2>&1 || true; } | grep_logs
  done

  if (( follow )); then
    args=()
    for key in "${keys[@]}"; do
      args+=(-u "$(unit_of "$key")")
    done
    [[ -n "$since" ]] && args+=(--since "$since")
    args+=(-n 0 --no-pager -f)
    printf '\n===== live (all selected) =====\n'
    if [[ -n "$filter" ]]; then
      "${SUDO[@]}" journalctl "${args[@]}" | grep_logs
    else
      exec "${SUDO[@]}" journalctl "${args[@]}"
    fi
  fi
fi
