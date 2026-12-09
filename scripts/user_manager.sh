#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage: sudo $0 [--dry-run] add <username> [developer|admin] [ssh_pubkey]"
    echo "       sudo $0 [--dry-run] delete <username> [developer|admin]"
}

DRY_RUN=false
if [[ "${1:-}" == "--dry-run" ]]; then
    DRY_RUN=true
    shift
fi
ACTION="${1:-}"
USERNAME="${2:-}"
GROUP="${3:-developer}"
PUBKEY="${4:-}"

if [[ $EUID -ne 0 && $DRY_RUN == false ]]; then
    echo "Must run as root" >&2
    exit 2
fi

valid_username() {
    [[ "$USERNAME" =~ ^[a-z][a-z0-9._-]{1,30}$ ]]
}

validate_pubkey() {
    local key="$1" tmp
    tmp=$(mktemp)
    printf '%s\n' "$key" > "$tmp"
    ssh-keygen -l -f "$tmp" >/dev/null 2>&1
    local rc=$?
    rm -f "$tmp"
    return "$rc"
}

has_effective_admin() {
    local candidate="$1"
    if ! id -nG "$candidate" 2>/dev/null | tr ' ' '\n' | grep -Eq '^(sudo|admin)$'; then
        return 1
    fi
    if command -v sudo >/dev/null 2>&1; then
        sudo -n -l -U "$candidate" 2>/dev/null | grep -Eq '\(ALL(:[^)]*)?\)|NOPASSWD: ALL|ALL[[:space:]]*$'
    else
        return 1
    fi
}

add_user() {
    valid_username || { echo "Invalid username: $USERNAME" >&2; exit 10; }
    [[ "$GROUP" =~ ^(admin|developer)$ ]] || { echo "Invalid group: $GROUP" >&2; exit 11; }
    if [[ -n "$PUBKEY" ]] && ! validate_pubkey "$PUBKEY"; then
        echo "Invalid OpenSSH public key" >&2
        exit 12
    fi
    if getent passwd "$USERNAME" >/dev/null; then
        echo "User $USERNAME already exists" >&2
        exit 13
    fi

    if $DRY_RUN; then
        echo "DRY-RUN: would add $USERNAME to $GROUP"
        [[ -n "$PUBKEY" ]] && echo "DRY-RUN: public key syntax valid"
        return
    fi

    groupadd -f "$GROUP"
    useradd -m -s /bin/bash -g "$GROUP" "$USERNAME"
    mkdir -p "/home/$USERNAME/.ssh"
    if [[ -n "$PUBKEY" ]]; then
        printf '%s\n' "$PUBKEY" > "/home/$USERNAME/.ssh/authorized_keys"
        chmod 600 "/home/$USERNAME/.ssh/authorized_keys"
    fi
    chmod 700 "/home/$USERNAME/.ssh"
    chown -R "$USERNAME:$GROUP" "/home/$USERNAME/.ssh"
    echo "User $USERNAME added to $GROUP"
}

delete_user() {
    valid_username || { echo "Invalid username: $USERNAME" >&2; exit 20; }
    getent passwd "$USERNAME" >/dev/null || { echo "User $USERNAME does not exist" >&2; exit 21; }

    if [[ "$GROUP" == "admin" ]] || id -nG "$USERNAME" 2>/dev/null | tr ' ' '\n' | grep -qx admin; then
        remaining_admin=false
        while IFS=: read -r candidate _; do
            [[ "$candidate" == "$USERNAME" ]] && continue
            if has_effective_admin "$candidate"; then
                remaining_admin=true
                break
            fi
        done < <(getent passwd)
        if [[ "$remaining_admin" == false ]]; then
            echo "Cannot remove last effective administrator" >&2
            exit 22
        fi
    fi

    home=$(getent passwd "$USERNAME" | cut -d: -f6)
    if [[ -d "$home" ]]; then
        archive_dir="/var/backups/offboarded-users"
        if $DRY_RUN; then
            echo "DRY-RUN: would archive $home to $archive_dir/$USERNAME-<timestamp>.tar.gz"
        else
            install -d -m 700 "$archive_dir"
            timestamp=$(date -u +%Y%m%dT%H%M%SZ)
            archive="$archive_dir/$USERNAME-$timestamp.tar.gz"
            tar -C "$(dirname "$home")" -czf "$archive" "$(basename "$home")"
            sha256sum "$archive" > "$archive.sha256"
            echo "Retention archive created: $archive"
        fi
    fi

    if $DRY_RUN; then
        echo "DRY-RUN: would delete $USERNAME"
        return
    fi

    if ! userdel -r "$USERNAME"; then
        echo "Failed to delete user $USERNAME" >&2
        exit 23
    fi
    echo "User $USERNAME deleted successfully"
}

case "$ACTION" in
    add) add_user ;;
    delete) delete_user ;;
    *) usage >&2; exit 64 ;;
esac
