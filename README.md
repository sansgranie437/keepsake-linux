# Keepsake Linux

Ubuntu 24.04 LTS, Cinnamon (or Xfce), snap blocked, Firefox as a .deb, Flatpak with Flathub,
and a live USB that keeps your files, settings and installed apps.

**Status: the build has not been run yet.** If it fails, send Claude the last 40 lines of the log.

## 1. Build the ISO

### On GitHub (no Linux needed)
1. Create a new **public** repository.
2. Upload `build.sh`, `make-usb.sh` and `README.md`.
3. Choose *Add file > Create new file*, name it `.github/workflows/build.yml`, and paste in that file.
4. Open *Actions > Build Keepsake ISO > Run workflow*.
5. Download the artifact from the finished run and unzip it.

### On an Ubuntu 24.04 PC or VM
    sudo ./build.sh                  # Cinnamon
    sudo DESKTOP=xfce ./build.sh     # lighter

Allow about 20 GB of free disk space.

## 2. Make the USB stick (16 GB or larger; it gets erased)

**Windows:** use Rufus. Select the ISO, drag *Persistent partition size* to the maximum, press Start,
and keep *ISO image mode* if asked.

**Linux:** find the stick with `lsblk`, then `sudo ./make-usb.sh keepsake-cinnamon-amd64.iso /dev/sdX`

## Good to know
- The stick is **not encrypted**. Anyone who has it can read your files.
- Shut down properly before pulling it out.
- Apps update with `apt` as usual. The kernel does not: rebuild the ISO for kernel updates.
- Back up your files before writing a new ISO to the stick.
- The keyboard layout and language can be changed in the desktop settings.
