#!/bin/bash
# The tests of the Linux microphone over a sound server of their own, with no device: it plays nothing, opens no microphone of this
# computer and ends with them. Needs a build of the tests, and pipewire, wireplumber, pipewire-pulse and pactl.
# usage: linux-sound-test.sh [seconds it may take] [test]
# With no test, the three groups that need a server run one after the other, each in a process and over a server of its own, and the
# seconds are for each. Side by side over one server, a test of the capture now and then ran out of its minute.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${2:-}" ]]; then
    failed=0
    for group in CaptureOnASoundServerTests VolumeOnASoundServerTests OwnSoundOnASoundServerTests; do bash scripts/linux-sound-test.sh "${1:-120}" "$group" || failed=1; done
    exit "$failed"
fi
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
mkdir -m 700 "$folder/run"
export XDG_RUNTIME_DIR=$folder/run PIPEWIRE_RUNTIME_DIR=$folder/run PULSE_SERVER=unix:$folder/run/pulse/native
export XDG_STATE_HOME=$folder/state XDG_CONFIG_HOME=$folder/config VERSAILLES_SOUND_SERVER_TEST=1
unset DISPLAY WAYLAND_DISPLAY
timeout "${1:-120}" dbus-run-session -- bash -c '
    pipewire > "$0/pipewire.log" 2>&1 & wireplumber > "$0/wireplumber.log" 2>&1 & pipewire-pulse > "$0/pulse.log" 2>&1 &
    export VERSAILLES_SOUND_SERVER_PID=$!
    trap "kill $(jobs -p | tr "\n" " ")" EXIT
    for _ in $(seq 50); do pactl info > /dev/null 2>&1 && break; sleep 0.1; done
    # One at a time: they share the server, and a session of the app gives the output its volume back under the test of another.
    swift test --skip-build --no-parallel --filter "$1"' "$folder" "$2"
