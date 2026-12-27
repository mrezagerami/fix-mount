#!/usr/bin/env bash
set -euo pipefail

# Fix filesystem dirty flag (e.g., NTFS) and mount external/USB drives.
# With no arguments, fixes and mounts the default Seagate Backup Plus partitions.
# With arguments, accepts block devices (/dev/sdb1, /dev/sdb, sdb1), UUIDs, or labels.

USER_NAME="${SUDO_USER:-$USER}"
USER_UID="$(id -u "$USER_NAME")"
USER_GID="$(id -g "$USER_NAME")"
MEDIA_BASE="/run/media/$USER_NAME"

# Default partitions when called without arguments. Format: "UUID|MountName"
DEFAULT_PARTITIONS=(
    "141E12DB1E12B628|Backup Plus"
    "C082B59782B59280|Apps"
)

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS] [TARGET...]

Fix NTFS dirty flag (or vfat/exfat errors) and mount, or safely unmount, external/USB drives.

Options:
  -u, --umount, --unmount   Safely unmount the target(s) instead of fixing/mounting
  -p, --power-off, --eject  Power off the underlying disk after unmounting (implies -u)
  -h, --help                Show this help message

TARGET can be any of:
  - Device path:     /dev/sdb1, /dev/sdb
  - Device name:     sdb1, sdb
  - Volume label:    DARYA, "Backup Plus"
  - Filesystem UUID: 4E5242B35242A017

If no TARGET is given, defaults to the Seagate Backup Plus partitions.
EOF
}

resolve_target() {
    local target="$1"
    local dev

    if [[ -b "$target" ]]; then
        printf '%s\n' "$target"
        return 0
    fi
    if [[ -b "/dev/$target" ]]; then
        printf '%s\n' "/dev/$target"
        return 0
    fi
    if dev="$(blkid -U "$target" 2>/dev/null)"; then
        printf '%s\n' "$dev"
        return 0
    fi
    if dev="$(blkid -L "$target" 2>/dev/null)"; then
        printf '%s\n' "$dev"
        return 0
    fi

    return 1
}

fix_and_mount_dev() {
    local dev="$1"
    local fallback_name="${2:-}"
    local fstype label uuid name existing_mount mountpoint

    fstype="$(lsblk -ndo FSTYPE "$dev" 2>/dev/null || true)"
    label="$(lsblk -ndo LABEL "$dev" 2>/dev/null || true)"
    uuid="$(lsblk -ndo UUID "$dev" 2>/dev/null || true)"
    name="${label:-${fallback_name:-${uuid:-$(basename "$dev")}}}"
    mountpoint="$MEDIA_BASE/$name"

    if [[ -z "$fstype" ]]; then
        echo "[SKIP] $dev has no filesystem."
        return 0
    fi

    if existing_mount="$(findmnt -rn -o TARGET -S "$dev" 2>/dev/null)"; then
        echo "[OK] $name ($dev) is already mounted at: $existing_mount"
        return 0
    fi

    case "$fstype" in
        ntfs|ntfs3)
            echo "[FIX] Running ntfsfix -d on $name ($dev)..."
            sudo ntfsfix -d "$dev"

            echo "[MOUNT] Trying udisksctl mount on $name ($dev)..."
            if udisksctl mount -b "$dev"; then
                return 0
            fi

            echo "[FALLBACK] udisksctl failed; mounting $name ($dev) with ntfs-3g at $mountpoint..."
            sudo mkdir -p "$mountpoint"
            sudo mount -t ntfs-3g -o "uid=${USER_UID},gid=${USER_GID},umask=022" "$dev" "$mountpoint"
            echo "[OK] Mounted $name ($dev) at: $mountpoint"
            ;;
        *)
            echo "[MOUNT] Trying udisksctl mount on $name ($dev) [$fstype]..."
            if udisksctl mount -b "$dev"; then
                return 0
            fi

            if [[ "$fstype" == "vfat" || "$fstype" == "exfat" ]]; then
                echo "[FIX] udisksctl failed; running fsck on $name ($dev) [$fstype]..."
                sudo fsck -a "$dev" || true
                udisksctl mount -b "$dev"
            else
                echo "[ERROR] Failed to mount $name ($dev) [$fstype]." >&2
                return 1
            fi
            ;;
    esac
}

umount_dev() {
    local dev="$1"
    local fallback_name="${2:-}"
    local label uuid name existing_mount

    label="$(lsblk -ndo LABEL "$dev" 2>/dev/null || true)"
    uuid="$(lsblk -ndo UUID "$dev" 2>/dev/null || true)"
    name="${label:-${fallback_name:-${uuid:-$(basename "$dev")}}}"

    if ! existing_mount="$(findmnt -rn -o TARGET -S "$dev" 2>/dev/null)"; then
        echo "[SKIP] $name ($dev) is not mounted."
        return 0
    fi

    echo "[UMOUNT] Unmounting $name ($dev) from $existing_mount..."
    if udisksctl unmount -b "$dev"; then
        return 0
    fi

    echo "[FALLBACK] udisksctl failed; unmounting $name ($dev) with sudo umount..."
    sudo umount "$dev"
    echo "[OK] Unmounted $name ($dev)."
}

power_off_disk() {
    local dev="$1"
    local dev_type pkname disk

    dev_type="$(lsblk -ndo TYPE "$dev" 2>/dev/null || true)"
    if [[ "$dev_type" == "disk" ]]; then
        disk="$dev"
    else
        pkname="$(lsblk -ndo PKNAME "$dev" 2>/dev/null || true)"
        if [[ -z "$pkname" ]]; then
            echo "[WARN] Could not determine parent disk for $dev; skipping power-off." >&2
            return 0
        fi
        disk="/dev/$pkname"
    fi

    echo "[EJECT] Powering off $disk..."
    udisksctl power-off -b "$disk"
}

process_target() {
    local action="$1"
    local power_off="$2"
    local target="$3"
    local dev dev_type part
    local -a parts=()

    if ! dev="$(resolve_target "$target")"; then
        echo "[ERROR] Target not found: $target" >&2
        return 1
    fi

    dev_type="$(lsblk -ndo TYPE "$dev" 2>/dev/null || true)"
    if [[ "$dev_type" == "disk" ]]; then
        mapfile -t parts < <(lsblk -nrpo NAME,TYPE "$dev" | awk '$2 == "part" {print $1}')
        if [[ ${#parts[@]} -gt 0 ]]; then
            for part in "${parts[@]}"; do
                if [[ "$action" == "umount" ]]; then
                    umount_dev "$part"
                else
                    fix_and_mount_dev "$part"
                fi
            done
            if [[ "$action" == "umount" && "$power_off" -eq 1 ]]; then
                power_off_disk "$dev"
            fi
            return 0
        fi
    fi

    if [[ "$action" == "umount" ]]; then
        umount_dev "$dev"
        if [[ "$power_off" -eq 1 ]]; then
            power_off_disk "$dev"
        fi
    else
        fix_and_mount_dev "$dev"
    fi
}

main() {
    local action="mount"
    local power_off=0
    local arg entry uuid name dev
    local status=0
    local -a targets=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                return 0
                ;;
            -u|--umount|--unmount)
                action="umount"
                shift
                ;;
            -p|--power-off|--eject)
                action="umount"
                power_off=1
                shift
                ;;
            --)
                shift
                targets+=("$@")
                break
                ;;
            -*)
                echo "[ERROR] Unknown option: $1" >&2
                usage >&2
                return 1
                ;;
            *)
                targets+=("$1")
                shift
                ;;
        esac
    done

    if [[ ${#targets[@]} -eq 0 ]]; then
        for entry in "${DEFAULT_PARTITIONS[@]}"; do
            uuid="${entry%%|*}"
            name="${entry#*|}"
            if ! dev="$(blkid -U "$uuid" 2>/dev/null)"; then
                echo "[SKIP] $name (UUID=$uuid) not found. Is the external drive plugged in?"
                continue
            fi
            if [[ "$action" == "umount" ]]; then
                umount_dev "$dev" "$name" || status=1
            else
                fix_and_mount_dev "$dev" "$name" || status=1
            fi
        done
        if [[ "$action" == "umount" && "$power_off" -eq 1 && -n "${dev:-}" ]]; then
            power_off_disk "$dev" || status=1
        fi
        return "$status"
    fi

    for arg in "${targets[@]}"; do
        process_target "$action" "$power_off" "$arg" || status=1
    done

    return "$status"
}

main "$@"
