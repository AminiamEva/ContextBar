#!/usr/bin/env bash
set -euo pipefail

archive="${1:?Pass the packaged ZIP}"
temporary_dir="$(mktemp -d)"
app_pid=
cleanup() {
    if [[ -n "$app_pid" ]]; then
        kill "$app_pid" 2>/dev/null || true
    fi
    rm -rf "$temporary_dir"
}
trap cleanup EXIT

ditto -x -k "$archive" "$temporary_dir"
app="$temporary_dir/ContextBar.app"
codesign --verify --deep --strict --verbose=2 "$app"
"$app/Contents/MacOS/ContextBar" --smoke-test &
app_pid=$!

for ((attempt = 0; attempt < 30; attempt++)); do
    if ! kill -0 "$app_pid" 2>/dev/null; then
        finished_pid="$app_pid"
        app_pid=
        wait "$finished_pid"
        echo "AppKit launch smoke test passed."
        exit 0
    fi
    sleep 1
done

echo "AppKit launch smoke test timed out." >&2
exit 1
