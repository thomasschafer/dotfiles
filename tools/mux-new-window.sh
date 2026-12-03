#!/bin/bash

# Runs a command floating over the current Herdr app tab (or in a new Rex
# tab), tagging it with $HELIX_PANE so tools spawned from it (lazygit, yazi,
# etc.) can send commands back to the Helix pane that launched them. Called
# from the Helix keybindings in helix/config.template.toml.

USAGE="Usage: ${0##*/} [-e KEY=VALUE]... <command>"

ENV_ARGS=()
while [ "$1" = "-e" ]; do
    ENV_ARGS+=("$2")
    shift 2
done

if [ "$#" -eq 0 ]; then
    echo "$USAGE"
    exit 1
fi

# What the new tab or float runs, followed by any KEY=VALUE arguments: one
# bash that exports them, then runs the command as a shell would. One program
# rather than env and then a shell, as every program start costs time (and
# macOS's /bin/sh is itself a launcher that starts another shell).
# shellcheck disable=SC2016 # expanded by the tab's bash, not here
RUN=(/bin/bash -c '(($# > 1)) && export "${@:2}"; eval "$1"' mux-new-window "$*")

# Sets JSON to $1 as a JSON string. Fails on control characters other than
# newline, tab and carriage return, which no caller passes.
json_string() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\n'/\\n}
    s=${s//$'\t'/\\t}
    s=${s//$'\r'/\\r}
    if [[ "$s" == *[$'\x01'-$'\x1f']* ]]; then
        echo "mux-new-window: can't pass a control character in: $1" >&2
        return 1
    fi
    JSON="\"$s\""
}

if [ -n "$REX_SESSION" ]; then
    # Rex sets REX_BIN_DIR in its terminals, but a command Rex starts gets the
    # login shell's PATH, which leaves it out.
    REX="${REX_BIN_DIR:?REX_SESSION is set without REX_BIN_DIR}/rex"
    # rex run has no flag for the environment, so RUN exports it. Rex closes
    # the tab when the command exits. Its stdout is dropped as this runs via
    # Helix's `:sh`, which would show any output in a scratch buffer.
    exec "$REX" run -- "${RUN[@]}" "HELIX_PANE=$REX_BLOCK" "${ENV_ARGS[@]}" >/dev/null
fi

if [ -n "$HC_TERMINAL_ID" ]; then
    # The Herdr app's terminals run in herdr-core, which gives each one its
    # address as $HC_TERMINAL_ID. Place "peek" starts the command as a
    # sub-agent of this terminal and floats it over the tab, closing when the
    # command exits (its "keep" button turns it into a tab instead). It runs
    # with the core's environment, which comes from wherever the core was
    # started (maybe the Dock), so it gets this PATH rather than the core's.
    #
    # Every program start costs tens of milliseconds here, so this writes the
    # JSON with bash rather than jq.
    ARGV_JSON=""
    for ARG in "${RUN[@]}" "PATH=$PATH" "HELIX_PANE=$HC_TERMINAL_ID" "${ENV_ARGS[@]}"; do
        json_string "$ARG" || exit 1
        ARGV_JSON+="${ARGV_JSON:+,}$JSON"
    done
    json_string "$PWD" || exit 1
    FOLDER_JSON=$JSON
    REQUEST="{\"place\":\"peek\",\"parent\":\"$HC_TERMINAL_ID\",\"folder\":$FOLDER_JSON,\"argv\":[$ARGV_JSON]}"
    # `do` prints the new terminal on success, which would land in a Helix
    # scratch buffer, and an error on failure.
    if ! REPLY=$(herdr-app "do" terminal.open "$REQUEST"); then
        echo "mux-new-window: ${REPLY:-herdr-app do terminal.open failed}" >&2
        exit 1
    fi
    # A Herdr without place "peek" makes a tab instead.
    if [[ "$REPLY" == *'"tab"'* ]]; then
        echo "mux-new-window: this Herdr can't float terminals, so it opened a tab" >&2
        exit 1
    fi
    exit 0
fi

echo "mux-new-window: not running inside the Herdr app or Rex" >&2
exit 1
