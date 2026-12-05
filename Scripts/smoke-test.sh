#!/usr/bin/env bash
set -euo pipefail

archive="${1:?Pass the packaged ZIP}"
temporary_dir="$(mktemp -d)"
launcher_pid=
cleanup() {
    if [[ -n "$launcher_pid" ]]; then
        kill "$launcher_pid" 2>/dev/null || true
    fi
    rm -rf "$temporary_dir"
}
trap cleanup EXIT

ditto -x -k "$archive" "$temporary_dir"
app="$temporary_dir/ContextBar.app"
marker="$temporary_dir/launch-result"
codesign --verify --deep --strict --verbose=2 "$app"
icon="$(plutil -extract CFBundleIconFile raw -o - "$app/Contents/Info.plist")"
test "$icon" = AppIcon.icns
test -s "$app/Contents/Resources/$icon"
python3 "$(dirname "$0")/smoke-browser-media.py" "$app"
python3 "$(dirname "$0")/smoke-update.py" "$app"
open -n -W "$app" --args --smoke-test "$marker" &
launcher_pid=$!

for ((attempt = 0; attempt < 30; attempt++)); do
    if ! kill -0 "$launcher_pid" 2>/dev/null; then
        finished_pid="$launcher_pid"
        launcher_pid=
        wait "$finished_pid"
        if [[ -f "$marker" ]]; then
            cat "$marker"
            exit 0
        fi
        if [[ -f "$marker.error" ]]; then
            cat "$marker.error" >&2
            echo >&2
        fi
        echo "Launch Services returned before ContextBar confirmed startup." >&2
        exit 1
    fi
    sleep 1
done

echo "Launch Services smoke test timed out." >&2
exit 1
