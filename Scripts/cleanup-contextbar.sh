#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash cleanup-contextbar.sh [--dry-run] [--keep-permissions]

Moves ContextBar's caches and saved windows to a backup folder. By default,
also resets Accessibility and Input Monitoring for the current user.
The app and its preferences stay in place.

--dry-run           Preview changes without moving files or resetting permissions.
--keep-permissions  Move caches and saved windows only.
--help              Show this help.
EOF
}

dry_run=false
reset_permissions=true
for argument in "$@"; do
    case "$argument" in
        --dry-run) dry_run=true ;;
        --keep-permissions) reset_permissions=false ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$argument" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ "$(/usr/bin/uname -s)" != "Darwin" ]]; then
    printf 'Run this script on the Mac where ContextBar is installed.\n' >&2
    exit 1
fi
if [[ "$UID" -eq 0 ]]; then
    printf 'Run this script from your own account, without sudo.\n' >&2
    exit 1
fi
if ! "$dry_run" && /usr/bin/pgrep -x -u "$UID" ContextBar >/dev/null; then
    printf 'Quit ContextBar from its menu bar icon first, then rerun this script.\n' >&2
    exit 1
fi

bundle_id=io.github.aminiameva.contextbar
library="${HOME:?Home directory is unavailable}/Library"
backup=
result=0

for relative_path in "Caches/$bundle_id" "HTTPStorages/$bundle_id" "Saved Application State/$bundle_id.savedState"; do
    entry="$library/$relative_path"
    [[ -e "$entry" || -L "$entry" ]] || continue

    if "$dry_run"; then
        printf 'Would move to backup: %s\n' "$entry"
        continue
    fi

    if [[ -z "$backup" ]]; then
        /bin/mkdir -p "$library/Caches"
        backup="$(/usr/bin/mktemp -d "$library/Caches/ContextBar-cleanup.XXXXXXXX")"
    fi
    destination="$backup/$relative_path"
    /bin/mkdir -p "${destination%/*}"
    if /bin/mv "$entry" "$destination"; then
        printf 'Moved: %s\n' "$entry"
    else
        result=1
    fi
done

if [[ -n "$backup" ]]; then
    printf 'Backup: %s\n' "$backup"
fi

if "$reset_permissions"; then
    for service in Accessibility ListenEvent; do
        if "$dry_run"; then
            printf 'Would run: /usr/bin/tccutil reset %s %s\n' "$service" "$bundle_id"
        elif ! /usr/bin/tccutil reset "$service" "$bundle_id"; then
            printf 'Could not reset %s for ContextBar. Keep the app installed and rerun the cleanup.\n' "$service" >&2
            result=1
        fi
    done
fi

if "$dry_run"; then
    printf 'Preview complete. No changes were made.\n'
elif [[ "$result" -eq 0 ]] && "$reset_permissions"; then
    printf 'Cleanup complete. Reopen ContextBar and grant the permissions you use.\n'
elif [[ "$result" -eq 0 ]]; then
    printf 'Cleanup complete. Permissions were kept.\n'
fi
exit "$result"
