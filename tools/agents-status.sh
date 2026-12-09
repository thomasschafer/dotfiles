#!/usr/bin/env bash
# Reports on each launchd agent that should keep running, and on each scheduled job that hasn't
# succeeded recently enough (see job-health), so neither goes unnoticed. Exits 1 if an agent has
# stopped or a job is overdue.
#
# Usage: agents-status [--quiet | --notify]
#   --quiet    prints nothing unless something is wrong, and then only a line each, for checking
#              when a shell starts.
#   --notify   like --quiet, and also sends a macOS notification, at most once a day each.
#
# Expects AGENTS_FILE in the environment, which the agents-status wrapper sets: one line per
# agent with its name, launchd label and log file, separated by tabs.

set -euo pipefail

quiet=false
notify=false
case "${1:-}" in
    --quiet) quiet=true ;;
    --notify) quiet=true notify=true ;;
    "") ;;
    *)
        echo "Usage: agents-status [--quiet | --notify]" >&2
        exit 1
        ;;
esac
[ -n "${AGENTS_FILE:-}" ] || {
    echo "agents-status: run this through the agents-status command" >&2
    exit 1
}

uid=$(id -u)
home_dir="~"
stopped=0
while IFS=$'\t' read -r name label log; do
    [ -n "$name" ] || continue
    short_log="${log/#"$HOME"/$home_dir}"
    info=$(launchctl print "gui/$uid/$label" 2>/dev/null || true)
    if grep -q '^\s*state = running' <<<"$info"; then
        $quiet || printf '%s: running · log %s\n' "$name" "$short_log"
        continue
    fi
    stopped=1
    exit_code=$(grep -m1 'last exit code' <<<"$info" | sed 's/.*= //' || true)
    if $notify; then
        job-health notify "$name" stopped "Not running (last exit code ${exit_code:-unknown}). Log: $short_log"
    fi
    if $quiet; then
        printf '%s: not running (last exit code %s); see agents-status\n' "$name" "${exit_code:-unknown}" >&2
    else
        printf '%s: not running (last exit code %s); the end of %s:\n' "$name" "${exit_code:-unknown}" "$short_log" >&2
        tail -n 10 "$log" 2>/dev/null | sed 's/^/    /' >&2 || true
    fi
done <"$AGENTS_FILE"

check_args=()
$notify && check_args+=(--notify)
overdue=0
report=$(job-health check "${check_args[@]}") || overdue=$?
# Exit codes above 1 mean job-health itself failed, which its own message on stderr explains.
[ "$overdue" -le 1 ] || exit "$overdue"
if [ -n "$report" ]; then
    printf '%s\n' "$report" >&2
elif ! $quiet; then
    echo "Scheduled jobs: all succeeded recently"
fi
[ "$stopped" -eq 0 ] && [ "$overdue" -eq 0 ]
