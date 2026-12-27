# `fix-mount-seagate.sh`

A helper script to clear filesystem dirty flags (such as NTFS volumes marked dirty by Windows) and mount or safely unmount external and USB drives on Linux.

## Prerequisites

Standard Linux utilities used by the script:
- `ntfsfix` and `ntfs-3g` (`ntfs-3g` package)
- `udisksctl` (`udisks2` package)
- `lsblk`, `blkid`, `findmnt` (`util-linux`)
- `sudo` privileges (required only for `ntfsfix`, `fsck`, or fallback `mount`/`umount`)

---

## Usage

```bash
~/scripts/fix-mount-seagate.sh [OPTIONS] [TARGET...]
```

### Options

| Option | Description |
| --- | --- |
| `-u`, `--umount`, `--unmount` | Safely unmount the target(s) instead of fixing and mounting |
| `-p`, `--power-off`, `--eject` | Unmount the target(s) and power off the underlying disk (implies `-u`) |
| `-h`, `--help` | Show usage information |

### Supported `TARGET` Formats

You can pass one or more targets in any of these forms:
- **Device path**: `/dev/sdb1`, `/dev/sdb`
- **Short device name**: `sdb1`, `sdb`
- **Volume label**: `DARYA`, `"Backup Plus"`
- **Filesystem UUID**: `4E5242B35242A017`

If you pass a **whole disk** (e.g. `/dev/sdb`), the script automatically processes all of its partitions and skips any partition without a filesystem.

If **no `TARGET`** is given, the script defaults to the Seagate Backup Plus partitions configured in `DEFAULT_PARTITIONS` (`Backup Plus` and `Apps`).

---

## Step-by-Step Guide

### 1. Find Your Drive's Name, Label, or UUID

Before running the script on a new USB drive, list your connected block devices:

```bash
lsblk -o NAME,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINT
```

Look for your USB drive (for example `sdb1` with label `DARYA` and UUID `4E5242B35242A017`).

### 2. Fix and Mount a USB Flash Drive or External Disk

Pass the label, device, or UUID as an argument:

```bash
~/scripts/fix-mount-seagate.sh DARYA
# or
~/scripts/fix-mount-seagate.sh /dev/sdb1
# or
~/scripts/fix-mount-seagate.sh /dev/sdb
```

Enter your `sudo` password if prompted (needed for `ntfsfix -d`).

### 3. Fix and Mount the Default Seagate Backup Plus Drive

Run the script with no arguments:

```bash
~/scripts/fix-mount-seagate.sh
```

### 4. Safely Unmount (and Eject) a Drive

To unmount a partition without powering off the USB port:

```bash
~/scripts/fix-mount-seagate.sh -u DARYA
```

To unmount **and** safely power off the USB device so you can unplug it:

```bash
~/scripts/fix-mount-seagate.sh -p /dev/sdb
```

To unmount the default Seagate partitions:

```bash
~/scripts/fix-mount-seagate.sh -u
```

---

## How It Works

1. **Mount mode (default)**:
   - Checks if the partition is already mounted (`findmnt`). If so, skips it.
   - For **NTFS** (`ntfs` / `ntfs3`): runs `sudo ntfsfix -d` to clear the dirty flag, then mounts via `udisksctl mount -b` (mounting under `/run/media/$USER/<Label>`). If `udisksctl` fails, falls back to `sudo mount -t ntfs-3g`.
   - For **other filesystems**: tries `udisksctl mount -b`. If that fails on `vfat` or `exfat`, runs `sudo fsck -a` and retries.
2. **Unmount mode (`-u` / `-p`)**:
   - Checks if the partition is mounted. If not, skips it.
   - Unmounts with `udisksctl unmount -b`, falling back to `sudo umount` if it was mounted by root (e.g. via the `ntfs-3g` fallback).
   - If `-p` / `--power-off` / `--eject` is set, calls `udisksctl power-off -b` on the parent disk.

---

## Troubleshooting

- **`[ERROR] Target not found: ...`**: Make sure the USB drive is plugged in and check `lsblk` for the current device name or label.
- **`target is busy` when unmounting**: Close any terminal, file manager window, or application currently using files on the drive, then run `-u` or `-p` again.
- **Permission denied / `sudo` prompt**: `ntfsfix` and fallback `mount`/`umount` require administrator privileges; run the script from an interactive terminal so you can enter your password.
