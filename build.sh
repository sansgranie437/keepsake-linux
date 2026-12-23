#!/usr/bin/env bash
# Builds Keepsake Linux: Ubuntu 24.04 LTS, no snap, live USB with persistence.
# Run on Ubuntu 24.04 (x86_64):  sudo ./build.sh
set -euo pipefail

DESKTOP="${DESKTOP:-lxqt}"              # lxqt (lightest), xfce or cinnamon
SUITE=noble
MIRROR="${MIRROR:-http://archive.ubuntu.com/ubuntu}"
NAME="Keepsake Linux"
OUT="$(pwd)/keepsake-${DESKTOP}-amd64.iso"
# Fixed on purpose: files under here get deleted
readonly WORK=/var/tmp/keepsake-build
readonly ROOT=/var/tmp/keepsake-build/root
readonly ISO=/var/tmp/keepsake-build/iso
MOZ_FPR=35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3

[[ $EUID -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ $DESKTOP =~ ^(lxqt|xfce|cinnamon)$ ]] || { echo "DESKTOP must be lxqt, xfce or cinnamon" >&2; exit 1; }

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y debootstrap squashfs-tools xorriso \
  mtools dosfstools grub-pc-bin grub-common shim-signed grub-efi-amd64-signed curl gnupg

unmount_all() {
  local m
  for m in dev/pts dev proc sys run; do
    if mountpoint -q "$ROOT/$m"; then umount -l "$ROOT/$m"; fi
  done
}
still_mounted() { grep -q "^$ROOT/" < <(findmnt -rn -o TARGET); }
trap unmount_all EXIT

unmount_all
if still_mounted; then echo "Old build is still mounted. Reboot, then retry." >&2; exit 1; fi
rm -rf --one-file-system /var/tmp/keepsake-build
mkdir -p "$ROOT" "$ISO"/{casper,.disk,boot/grub/i386-pc,EFI/boot}

debootstrap --arch=amd64 --components=main,restricted,universe,multiverse \
  "$SUITE" "$ROOT" "$MIRROR"

mount --bind /dev "$ROOT/dev"
mount --make-private "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
mount -t proc proc "$ROOT/proc"
mount -t sysfs sys "$ROOT/sys"
mount -t tmpfs tmpfs "$ROOT/run"

in_root() {
  chroot "$ROOT" /usr/bin/env HOME=/root LC_ALL=C DEBIAN_FRONTEND=noninteractive "$@"
}
apt_install() { in_root apt-get install -y "$@"; }

set_dns() {
  local src=/etc/resolv.conf
  [[ -s /run/systemd/resolve/resolv.conf ]] && src=/run/systemd/resolve/resolv.conf
  rm -f /var/tmp/keepsake-build/root/etc/resolv.conf
  cp -L "$src" "$ROOT/etc/resolv.conf"
}

# Do not start services inside the build
printf '#!/bin/sh\nexit 101\n' > "$ROOT/usr/sbin/policy-rc.d"
chmod +x "$ROOT/usr/sbin/policy-rc.d"

cat > "$ROOT/etc/apt/sources.list" <<EOS
deb $MIRROR $SUITE main restricted universe multiverse
deb $MIRROR $SUITE-updates main restricted universe multiverse
deb http://security.ubuntu.com/ubuntu $SUITE-security main restricted universe multiverse
EOS

# Block snap, the same way Linux Mint does
cat > "$ROOT/etc/apt/preferences.d/nosnap.pref" <<'EOS'
Package: snapd
Pin: release a=*
Pin-Priority: -10
EOS

set_dns
in_root apt-get update
apt_install ca-certificates systemd-resolved
set_dns
in_root apt-get -y dist-upgrade

# Firefox as a real .deb from Mozilla (Ubuntu's own package is a snap)
install -d -m 0755 "$ROOT/etc/apt/keyrings"
curl -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg \
  -o "$ROOT/etc/apt/keyrings/packages.mozilla.org.asc"
got=$(gpg --show-keys --with-colons "$ROOT/etc/apt/keyrings/packages.mozilla.org.asc" \
  | awk -F: '$1=="fpr" && !seen {print $10; seen=1}')
[[ $got == "$MOZ_FPR" ]] || { echo "Mozilla key fingerprint mismatch: $got" >&2; exit 1; }
echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" \
  > "$ROOT/etc/apt/sources.list.d/mozilla.list"
cat > "$ROOT/etc/apt/preferences.d/mozilla.pref" <<'EOS'
Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000
EOS
in_root apt-get update

# Live-boot tools first, so casper.conf is in place before the initramfs is built
apt_install casper user-setup initramfs-tools
cat > "$ROOT/etc/casper.conf" <<'EOS'
export USERNAME="user"
export USERFULLNAME="Live User"
export HOST="keepsake"
export BUILD_SYSTEM="Ubuntu"
export FLAVOUR="Keepsake"
EOS

apt_install linux-generic-hwe-24.04 linux-firmware

case $DESKTOP in
  lxqt)     apt_install lxqt-core openbox lightdm lightdm-gtk-greeter network-manager-gnome ;;
  cinnamon) apt_install cinnamon nemo gnome-terminal lightdm slick-greeter ;;
  xfce)     apt_install xfce4 xfce4-goodies lightdm lightdm-gtk-greeter network-manager-gnome ;;
esac

apt_install xorg network-manager netplan.io sudo pipewire-audio pavucontrol-qt \
  bluez blueman firefox synaptic flatpak gparted kitty zram-tools \
  fonts-noto-core fonts-noto-color-emoji plymouth-theme-spinner nano curl

if [[ $DESKTOP == lxqt ]]; then
  apt_install featherpad qpdfview lximage-qt lxqt-archiver mpv
else
  apt_install cups system-config-printer gnome-disk-utility file-roller evince eog mousepad vlc
fi

# i3, offered as a second session on the login screen
apt_install i3 suckless-tools

# fastfetch from its official GitHub release (not reliably in Ubuntu 24.04)
curl -fsSL https://github.com/fastfetch-cli/fastfetch/releases/latest/download/fastfetch-linux-amd64.deb \
  -o "$ROOT/var/tmp/fastfetch.deb"
apt_install /var/tmp/fastfetch.deb
rm -f /var/tmp/keepsake-build/root/var/tmp/fastfetch.deb

# kitty as the default terminal
in_root update-alternatives --set x-terminal-emulator /usr/bin/kitty
echo 'TERMINAL=kitty' >> "$ROOT/etc/environment"
while read -r f; do
  sed -i 's/qterminal/kitty/g' "$f"
done < <(grep -rl qterminal "$ROOT/etc/xdg" "$ROOT/usr/share/lxqt" --include='*.conf' 2>/dev/null || true)
if [[ $DESKTOP == xfce ]]; then
  mkdir -p "$ROOT/etc/xdg/xfce4"
  echo 'TerminalEmulator=kitty' >> "$ROOT/etc/xdg/xfce4/helpers.rc"
fi

# Boot into the chosen desktop even though i3 is also installed
mkdir -p "$ROOT/etc/lightdm/lightdm.conf.d"
printf '[Seat:*]\nuser-session=%s\n' "$DESKTOP" > "$ROOT/etc/lightdm/lightdm.conf.d/50-keepsake.conf"

in_root flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

printf 'network:\n  version: 2\n  renderer: NetworkManager\n' > "$ROOT/etc/netplan/01-network-manager.yaml"
chmod 600 "$ROOT/etc/netplan/01-network-manager.yaml"

# The live user has no password, so never lock the screen
if [[ $DESKTOP == cinnamon ]]; then
  apt_install dconf-cli
  mkdir -p "$ROOT/etc/dconf/profile" "$ROOT/etc/dconf/db/local.d"
  printf 'user-db:user\nsystem-db:local\n' > "$ROOT/etc/dconf/profile/user"
  printf '[org/cinnamon/desktop/screensaver]\nlock-enabled=false\n\n[org/cinnamon/desktop/default-applications/terminal]\nexec='"'"'kitty'"'"'\n' > "$ROOT/etc/dconf/db/local.d/00-keepsake"
  in_root dconf update
else
  in_root apt-get purge -y xfce4-screensaver xscreensaver light-locker
fi

# A live USB boots the kernel stored in the ISO, so apt kernel updates would only waste space
in_root apt-mark hold linux-generic-hwe-24.04 linux-image-generic-hwe-24.04 linux-headers-generic-hwe-24.04

# shellcheck disable=SC2016
if grep -q 'ok installed' < <(in_root dpkg-query -W -f='${Status}' snapd 2>/dev/null); then
  echo "snapd got installed, stopping." >&2; exit 1
fi

in_root update-initramfs -u
in_root apt-get clean

# Tidy up (unmount first, then delete)
unmount_all
if still_mounted; then echo "Still mounted, stopping." >&2; exit 1; fi
rm -f /var/tmp/keepsake-build/root/usr/sbin/policy-rc.d /var/tmp/keepsake-build/root/var/lib/dbus/machine-id
: > "$ROOT/etc/machine-id"
rm -rf /var/tmp/keepsake-build/root/tmp/* /var/tmp/keepsake-build/root/var/lib/apt/lists/*
ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"

# Assemble the ISO
kernel=$(find "$ROOT/boot" -name 'vmlinuz-*' | sort -V | tail -n1)
ver=${kernel##*/vmlinuz-}
cp "$kernel" "$ISO/casper/vmlinuz"
cp "$ROOT/boot/initrd.img-$ver" "$ISO/casper/initrd"
mksquashfs "$ROOT" "$ISO/casper/filesystem.squashfs" -noappend -comp zstd
du -sx --block-size=1 "$ROOT" | cut -f1 > "$ISO/casper/filesystem.size"
echo "$NAME 24.04 amd64 ($(date +%Y%m%d))" > "$ISO/.disk/info"

cat > "$ISO/boot/grub/grub.cfg" <<EOS
set timeout=5
set default=0

menuentry "$NAME (saves your files and settings)" {
    linux /casper/vmlinuz boot=casper persistent quiet splash ---
    initrd /casper/initrd
}
menuentry "$NAME (safe graphics, saves)" {
    linux /casper/vmlinuz boot=casper persistent nomodeset ---
    initrd /casper/initrd
}
menuentry "$NAME (nothing is saved)" {
    linux /casper/vmlinuz boot=casper nopersistent quiet splash ---
    initrd /casper/initrd
}
EOS

# UEFI boot with Ubuntu's signed loaders (for Secure Boot)
cp /usr/lib/shim/shimx64.efi.signed.latest "$ISO/EFI/boot/bootx64.efi"
cp /usr/lib/grub/x86_64-efi-signed/gcdx64.efi.signed "$ISO/EFI/boot/grubx64.efi"
cp /usr/lib/shim/mmx64.efi "$ISO/EFI/boot/mmx64.efi"
truncate -s 16M "$WORK/efi.img"
mkfs.vfat "$WORK/efi.img" >/dev/null
mmd -i "$WORK/efi.img" ::EFI ::EFI/boot
mcopy -i "$WORK/efi.img" "$ISO"/EFI/boot/*.efi ::EFI/boot/

# Legacy BIOS boot
cp /usr/lib/grub/i386-pc/*.mod /usr/lib/grub/i386-pc/*.lst "$ISO/boot/grub/i386-pc/"
grub-mkimage -O i386-pc-eltorito -p /boot/grub -o "$ISO/boot/grub/bios.img" \
  biosdisk iso9660 normal linux search configfile

xorriso -as mkisofs -r -V KEEPSAKE -J -joliet-long -l -iso-level 3 \
  -partition_offset 16 \
  --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img --mbr-force-bootable \
  -append_partition 2 28732ac11ff8d211ba4b00a0c93ec93b "$WORK/efi.img" \
  -appended_part_as_gpt -iso_mbr_part_type a2a0d0ebe5b9334487c068b6b72699c7 \
  -c /boot.catalog -b /boot/grub/bios.img -no-emul-boot -boot-load-size 4 \
  -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot -e '--interval:appended_partition_2:::' -no-emul-boot \
  -o "$OUT" "$ISO"

(cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256")
echo "Done: $OUT"
