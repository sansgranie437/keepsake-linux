#!/usr/bin/env bash
# Linux only. Writes the ISO to a USB stick and adds the persistence partition.
#   sudo ./make-usb.sh keepsake-cinnamon-amd64.iso /dev/sdX
# ERASES THE WHOLE STICK.
set -euo pipefail
iso=${1:?usage: make-usb.sh file.iso /dev/sdX}
dev=${2:?usage: make-usb.sh file.iso /dev/sdX}

[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
for c in sgdisk partprobe mkfs.ext4 wipefs; do
  command -v "$c" >/dev/null || { echo "Missing $c (sudo apt install gdisk parted)" >&2; exit 1; }
done
[[ -f $iso && -b $dev ]] || { echo "ISO or device not found." >&2; exit 1; }
[[ $(lsblk -dno TYPE "$dev") == disk ]] || { echo "Give the whole disk, not a partition." >&2; exit 1; }
[[ $(lsblk -dno TRAN "$dev" | tr -d ' ') == usb ]] || { echo "$dev is not a USB drive." >&2; exit 1; }

lsblk -o NAME,SIZE,MODEL,MOUNTPOINTS "$dev"
read -rp "Everything on $dev will be erased. Type $dev to continue: " ok
[[ $ok == "$dev" ]] || exit 1

while read -r m; do
  if [[ -n $m ]]; then umount "$m"; fi
done < <(lsblk -lnpo MOUNTPOINT "$dev")

wipefs -a "$dev"
dd if="$iso" of="$dev" bs=4M status=progress conv=fsync
sgdisk -e "$dev"
partprobe "$dev"; sleep 2
before=$(lsblk -lnpo NAME "$dev" | sort)
sgdisk -n 0:0:0 -t 0:8300 -c 0:writable "$dev"
partprobe "$dev"; sleep 2
part=$(comm -13 <(echo "$before") <(lsblk -lnpo NAME "$dev" | sort))
[[ -b $part ]] || { echo "Could not find the new partition." >&2; exit 1; }
mkfs.ext4 -F -L writable "$part"
sync
echo "Done. Boot from the stick and pick the first menu entry."
