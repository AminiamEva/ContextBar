#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash cleanup-contextbar.sh [--dry-run] [--keep-permissions] [--app /path/to/ContextBar.app]

Moves ContextBar's caches and saved windows to a backup folder. By default,
also resets Accessibility and Input Monitoring for the current user.
The app and its preferences stay in place.

--dry-run           Preview changes without moving files or resetting permissions.
--keep-permissions  Move caches and saved windows only.
--app PATH          Register this ContextBar.app before resetting permissions.
--help              Show this help.
EOF
}

dry_run=false
reset_permissions=true
app=
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --dry-run) dry_run=true ;;
        --keep-permissions) reset_permissions=false ;;
        --app)
            if [[ "$#" -lt 2 || -z "$2" ]]; then
                printf 'Pass a path to ContextBar.app after --app.\n' >&2
                exit 2
            fi
            app="$2"
            shift
            ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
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
user_home="${HOME:?Home directory is unavailable}"
library="$user_home/Library"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

is_contextbar_app() {
    local identifier
    identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)" || return 1
    [[ "$identifier" == "$bundle_id" && -x "$1/Contents/MacOS/ContextBar" ]]
}

if "$reset_permissions"; then
    if [[ -n "$app" ]]; then
        if ! is_contextbar_app "$app"; then
            printf 'Not a valid ContextBar.app: %s\n' "$app" >&2
            exit 2
        fi
    else
        for candidate in "/Applications/ContextBar.app" "$user_home/Applications/ContextBar.app" "$user_home/Downloads/ContextBar.app"; do
            if is_contextbar_app "$candidate"; then
                app="$candidate"
                break
            fi
        done
    fi
    if [[ -n "$app" ]]; then
        app="$(cd "$app" && /bin/pwd -P)"
    fi
fi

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
    if [[ -n "$app" ]]; then
        if "$dry_run"; then
            printf 'Would register: %s\n' "$app"
        elif "$lsregister" -f "$app"; then
            printf 'Registered: %s\n' "$app"
        else
            printf 'Could not register this copy. The reset will use the existing Launch Services record, if available.\n' >&2
        fi
    fi
    for service in Accessibility ListenEvent; do
        if "$dry_run"; then
            printf 'Would run: /usr/bin/tccutil reset %s %s\n' "$service" "$bundle_id"
        elif output="$(/usr/bin/tccutil reset "$service" "$bundle_id" 2>&1)"; then
            printf '%s\n' "$output"
        else
            printf '%s\n' "$output" >&2
            result=1
            case "$output" in
                *-10814*)
                    printf 'macOS cannot find ContextBar. Put ContextBar.app in Applications or rerun with --app and the path to an extracted ContextBar.app.\n' >&2
                    break
                    ;;
                *) printf 'Could not reset %s for ContextBar.\n' "$service" >&2 ;;
            esac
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
