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

# What the new tab runs, followed by any KEY=VALUE arguments: one bash that
# exports them, then runs the command as a shell would. One program rather
# than env and then a shell, as every program start costs time (and macOS's
# /bin/sh is itself a launcher that starts another shell).
# shellcheck disable=SC2016 # expanded by the tab's bash, not here
RUN=(/bin/bash -c '(($# > 1)) && export "${@:2}"; eval "$1"' mux-new-window "$*")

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
    # address as $HC_TERMINAL_ID. `hc run` starts the command as a child of
    # this terminal, without a pane, and the app's terminal.peek floats it
    # over the tab, closing when the command exits (its "keep" button turns
    # it into a tab instead). --no-notify stops the core typing notes about
    # the child into Helix, and --rm drops it from `hc ls` once it exits.
    # The child gets the core's environment, which comes from wherever it
    # was started (maybe the Dock), so it gets this PATH rather than the
    # core's.
    if ! REPLY=$(hc run --bg --json --no-notify --rm -- "${RUN[@]}" \
        "PATH=$PATH" "HELIX_PANE=$HC_TERMINAL_ID" "${ENV_ARGS[@]}"); then
        echo "mux-new-window: ${REPLY:-hc run failed}" >&2
        exit 1
    fi
    # Every program start costs tens of milliseconds here, so this reads and
    # writes the JSON with bash rather than jq. An address (t7, or machine/t7)
    # needs no escaping, and anything else fails the match.
    ADDRESS_RE='"address":"([A-Za-z0-9/_-]+)"'
    if ! [[ "$REPLY" =~ $ADDRESS_RE ]]; then
        echo "mux-new-window: no address in hc run's reply: $REPLY" >&2
        exit 1
    fi
    TERMINAL="${BASH_REMATCH[1]}"
    REQUEST=$(printf '{"terminal":"%s"}' "$TERMINAL")
    # The app hears about new terminals from the core up to a few hundred
    # milliseconds after `hc run` returns, and until then terminal.peek says
    # there's no such terminal. Each try takes long enough to pace the retries
    # without a sleep. Output is captured either way, as it would land in a
    # Helix scratch buffer.
    for ((try = 0; try < 100; try++)); do
        if REPLY=$(herdr-app "do" terminal.peek "$REQUEST" 2>&1); then
            exit 0
        fi
        [[ "$REPLY" == *"no running terminal"* ]] || break
    done
    echo "mux-new-window: ${REPLY:-herdr-app do terminal.peek failed}" >&2
    hc kill "$TERMINAL" >/dev/null 2>&1
    exit 1
fi

echo "mux-new-window: not running inside the Herdr app or Rex" >&2
exit 1
