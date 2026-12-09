#!/usr/bin/env bash
# Health tracking for scheduled jobs, so one that stops succeeding can't fail silently. Each job
# records its successes and failures here; `check` reports jobs that haven't succeeded within
# their maximum age, and `notify` sends a macOS notification at most once a day per job and kind.
#
# Usage:
#   job-health succeeded <job>               record a successful run
#   job-health failed <job> <message>        notify that a run failed
#   job-health check [--notify] [<job>...]   report overdue jobs (all registered jobs by default);
#                                            exits 1 if any is overdue
#   job-health last-success <job>            print the last success in epoch seconds, or 0
#   job-health notify <name> <kind> <message>
#                                            send a rate-limited notification about a job or
#                                            launchd agent
#
# Expects JOB_HEALTH_JOBS_FILE and JOB_HEALTH_STATE_DIR in the environment, which the job-health
# wrapper sets. The jobs file has one line per registered job with its name, maximum age in days
# and log location, separated by tabs. Each job's state lives in JOB_HEALTH_STATE_DIR/<job>.

set -euo pipefail

NOTIFY_REPEAT_SECONDS=$((24 * 3600))

die() {
    echo "job-health: $*" >&2
    exit 2
}

usage() {
    sed -n '/^# Usage:/,/^#$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
    exit 2
}

[ -n "${JOB_HEALTH_JOBS_FILE:-}" ] && [ -n "${JOB_HEALTH_STATE_DIR:-}" ] ||
    die "run this through the job-health command"

# Usage: job_line <job>
# Prints the job's line from the jobs file, failing if it isn't registered.
job_line() {
    local name max_age log
    while IFS=$'\t' read -r name max_age log; do
        if [ "$name" = "$1" ]; then
            printf '%s\t%s\t%s\n' "$name" "$max_age" "$log"
            return 0
        fi
    done <"$JOB_HEALTH_JOBS_FILE"
    die "unknown job '$1'; register it in agentsStatus.scheduledJobs"
}

# Usage: state_dir <name>
# Works for any launchd agent name, not only registered jobs, so agents-status can rate-limit its
# notifications about agents that should keep running.
state_dir() {
    [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid name '$1'"
    mkdir -p "$JOB_HEALTH_STATE_DIR/$1"
    printf '%s\n' "$JOB_HEALTH_STATE_DIR/$1"
}

# Usage: read_epoch <file>
# Prints the epoch stored in the file, or 0 if there is none.
read_epoch() {
    local value=0
    [ -f "$1" ] && value=$(<"$1")
    [[ "$value" =~ ^[0-9]+$ ]] || die "corrupt timestamp in $1"
    printf '%s\n' "$value"
}

format_epoch() {
    printf '%(%Y-%m-%d %H:%M)T\n' "$1"
}

cmd_succeeded() {
    [ $# -eq 1 ] || usage
    local dir
    job_line "$1" >/dev/null
    dir=$(state_dir "$1")
    echo "$EPOCHSECONDS" >"$dir/last-success"
    # The next failure or staleness should notify straight away.
    rm -f "$dir/notified-failed" "$dir/notified-stale"
}

cmd_last_success() {
    [ $# -eq 1 ] || usage
    job_line "$1" >/dev/null
    read_epoch "$(state_dir "$1")/last-success"
}

cmd_notify() {
    [ $# -eq 3 ] || usage
    local job="$1" kind="$2" message="$3" dir stamp last
    [[ "$kind" =~ ^[a-z-]+$ ]] || die "invalid notification kind '$kind'"
    dir=$(state_dir "$job")
    stamp="$dir/notified-$kind"
    last=$(read_epoch "$stamp")
    [ $((EPOCHSECONDS - last)) -ge "$NOTIFY_REPEAT_SECONDS" ] || return 0
    terminal-notifier -title "$job" -subtitle "$kind" -message "$message" \
        -group "job-health-$job-$kind" -sound default >/dev/null ||
        die "terminal-notifier failed to notify: $job: $message"
    echo "$EPOCHSECONDS" >"$stamp"
}

cmd_failed() {
    [ $# -eq 2 ] || usage
    local line log
    line=$(job_line "$1")
    IFS=$'\t' read -r _ _ log <<<"$line"
    echo "job-health: $1 failed: $2" >&2
    cmd_notify "$1" failed "$2 Logs: ${log/#"$HOME"/\~}"
}

cmd_check() {
    local notify=false
    if [ "${1:-}" = --notify ]; then
        notify=true
        shift
    fi
    local selected=("$@") job
    for job in "${selected[@]}"; do job_line "$job" >/dev/null; done

    local name max_age log dir last reference first_seen days last_text message overdue=0
    while IFS=$'\t' read -r name max_age log; do
        [ -n "$name" ] || continue
        if [ ${#selected[@]} -gt 0 ] && [[ ! " ${selected[*]} " == *" $name "* ]]; then
            continue
        fi
        [[ "$max_age" =~ ^[0-9]+$ ]] || die "invalid maximum age for $name in $JOB_HEALTH_JOBS_FILE"
        dir=$(state_dir "$name")
        last=$(read_epoch "$dir/last-success")
        reference="$last"
        if [ "$reference" -eq 0 ]; then
            # A job that has never succeeded is overdue once its maximum age has passed since
            # it was first checked.
            [ -f "$dir/first-seen" ] || echo "$EPOCHSECONDS" >"$dir/first-seen"
            first_seen=$(read_epoch "$dir/first-seen")
            reference="$first_seen"
        fi
        [ $((EPOCHSECONDS - reference)) -gt $((max_age * 86400)) ] || continue

        overdue=1
        days=$(((EPOCHSECONDS - reference) / 86400))
        last_text=never
        [ "$last" -gt 0 ] && last_text=$(format_epoch "$last")
        message="No successful run for $days days (last: $last_text). Logs: ${log/#"$HOME"/\~}"
        printf '%s: %s\n' "$name" "$message"
        if $notify; then
            cmd_notify "$name" stale "$message"
        fi
    done <"$JOB_HEALTH_JOBS_FILE"
    return "$overdue"
}

command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
    succeeded) cmd_succeeded "$@" ;;
    failed) cmd_failed "$@" ;;
    check) cmd_check "$@" ;;
    last-success) cmd_last_success "$@" ;;
    notify) cmd_notify "$@" ;;
    *) usage ;;
esac
