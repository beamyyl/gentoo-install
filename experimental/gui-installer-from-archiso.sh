#!/bin/bash
# Standalone experimental YAGIS installer with inline sources.

# HEY YOU, YES YOU!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
# THIS GUI VERSION IS VIBECODED!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
# MADE WITH CODEX, GPT-6.2-SOL!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
# HIGHLY EXPERIMENTAL, BUT WORKS!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!

set -e
bundle_dir=$(mktemp -d)
cleanup() {
    for file in gentoo-install gentoo-install.sh installer-ui.py gentoo-signet.svg; do
        if [[ -e "$bundle_dir/$file" ]]; then
            unlink "$bundle_dir/$file"
        fi
    done
    rmdir "$bundle_dir"
}
trap cleanup EXIT

cat > "$bundle_dir/gentoo-install" <<'YAGIS_LAUNCHER'
#!/bin/bash
set -e

directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
run_gui() {
    if [[ -d /run/systemd/system ]] && command -v systemd-inhibit >/dev/null; then
        systemd-inhibit --what=sleep:idle --mode=block --who=YAGIS \
            --why="Gentoo installation in progress" python3 "$directory/installer-ui.py" "$1"
    else
        python3 "$directory/installer-ui.py" "$1"
    fi
}

# startx splits client arguments. Use this executable as its client and
# pass the session settings through the environment.
if [[ ${YAGIS_X_SESSION:-} == 1 ]]; then
    openbox >>"$YAGIS_X_LOG" 2>&1 &
    if command -v xset >/dev/null; then
        xset s off >>"$YAGIS_X_LOG" 2>&1 || true
        xset -dpms >>"$YAGIS_X_LOG" 2>&1 || true
    fi
    status=0
    GDK_BACKEND=x11 run_gui "$YAGIS_X_TOOLKIT" >>"$YAGIS_X_LOG" 2>&1 || status=$?
    printf '\nYAGIS exit status: %s\n' "$status" >>"$YAGIS_X_LOG"
    exit "$status"
fi

toolkit=4
terminal_package=vte4
restore_date=no
case "${1:-}" in
    --gtk3) toolkit=3; terminal_package=vte3; shift ;;
    --restore-date) restore_date=yes; shift ;;
    --help|-h) echo "Usage: ./gentoo-install [--gtk3 | --restore-date]"; exit 0 ;;
esac
if (( $# || EUID != 0 )); then
    echo "Run as root: ./gentoo-install [--gtk3 | --restore-date]" >&2
    exit 1
fi

if [[ $restore_date == yes ]]; then
    if ! command -v pacman >/dev/null || ! grep -qx 'ID=arch' /etc/os-release ||
        ! mountpoint -q /run/archiso/cowspace; then
        echo "--restore-date must run in an Archiso live session." >&2
        exit 1
    fi

    iso_version=
    if [[ -r /version ]]; then
        iso_version=$(cat /version)
    fi
    if [[ -z $iso_version ]]; then
        iso_version=$(sed -n 's/^IMAGE_VERSION=//p' /etc/os-release)
        iso_version=${iso_version#\"}
        iso_version=${iso_version%\"}
    fi
    if [[ ! $iso_version =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}$ ]]; then
        echo "Could not read the Arch ISO date from /version or /etc/os-release." >&2
        exit 1
    fi

    mirrorlist=/etc/pacman.d/mirrorlist
    backup="$mirrorlist.live-backup"
    if [[ ! -e $backup ]]; then
        cp -- "$mirrorlist" "$backup"
    fi
    printf 'Server = https://archive.archlinux.org/repos/%s/$repo/os/$arch\n' \
        "${iso_version//.//}" > "$mirrorlist"
    pacman -Syy
    echo "Pacman is using the $iso_version archive snapshot. Previous mirror list: $backup"
    exit 0
fi

if command -v pacman >/dev/null && grep -qx 'ID=arch' /etc/os-release; then
    cowspace=/run/archiso/cowspace
    if [[ $(findmnt -rn -o FSTYPE --mountpoint "$cowspace") == tmpfs ]]; then
        read -r blocks block_size < <(stat -f -c '%b %S' -- "$cowspace")
        if (( blocks * block_size < 2 * 1024 * 1024 * 1024 )); then
            echo "Growing the Archiso live overlay to 2 GiB."
            if ! mount -o remount,size=2G "$cowspace"; then
                echo "Could not grow the Archiso live overlay. Check the mount and retry." >&2
                exit 1
            fi
        fi
    fi
    pacman -Sy xorg --needed --noconfirm
    pacman -S --needed --noconfirm python-gobject "$terminal_package" xorg-xinit openbox links noto-fonts
fi

if ! command -v python3 >/dev/null; then
    echo "The graphical installer requires Python 3 and PyGObject." >&2
    exit 1
fi

if ! python3 "$directory/installer-ui.py" "$toolkit" --check; then
    if [[ $toolkit == 4 ]] && python3 "$directory/installer-ui.py" 3 --check; then
        echo "GTK 4 could not load. Starting with the installed GTK 3 runtime." >&2
        toolkit=3
    else
        echo "A compatible GTK/VTE runtime is required. Try ./gentoo-install --gtk3." >&2
        exit 1
    fi
fi

if [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]]; then
    run_gui "$toolkit"
    exit 0
fi
if ! command -v startx >/dev/null || ! command -v openbox >/dev/null; then
    echo "Start a graphical session or install Xorg, xinit and Openbox on the live system." >&2
    exit 1
fi
# Keep GTK startup errors visible after startx switches back to the original VT.
startup_log=$(mktemp /tmp/yagis-x.XXXXXXXX)
echo "Starting the installer on X11. Session log: $startup_log"
if ! YAGIS_X_SESSION=1 YAGIS_X_TOOLKIT="$toolkit" YAGIS_X_LOG="$startup_log" \
    startx "$directory/gentoo-install"; then
    echo "The X session failed. See $startup_log for details." >&2
fi
if ! grep -Fxq 'YAGIS exit status: 0' "$startup_log"; then
    echo "The graphical installer failed to launch or exited unexpectedly. Log: $startup_log" >&2
    cat "$startup_log" >&2
    exit 1
fi
unlink "$startup_log"
YAGIS_LAUNCHER

cat > "$bundle_dir/gentoo-install.sh" <<'YAGIS_BACKEND'
#!/bin/bash
# =============================================================================
# YAGIS (Yet Another Gentoo Install Script)
# Supports: UEFI / BIOS + OpenRC / systemd + binpkgs + glibc / musl
# =============================================================================

set -e

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
report_error() {
    if [ -n "${YAGIS_ERROR_FILE:-}" ]; then
        printf '%s\n' "$*" > "$YAGIS_ERROR_FILE"
    fi
}
die()   { echo -e "${RED}[FAIL]${NC}  $*"; report_error "$*"; exit 1; }
if [ -n "${YAGIS_ERROR_FILE:-}" ]; then
    trap 'report_error "Installer command failed at line $LINENO (status $?). See the console for its output."' ERR
fi
ask()   { echo -e "${CYAN}[INPUT]${NC} $*"; }

for cmd in arch-chroot genfstab links; do
    command -v "$cmd" &>/dev/null || die "'$cmd' not found. Are you booted from the Gentoo/Arch live ISO?"
done

clear
echo ""
echo -e "${CYAN}============================================================${NC}"
echo -e "${CYAN}=                    GENTOO INSTALLER                      =${NC}"
echo -e "${CYAN}============================================================${NC}"
echo ""
info "This script will install Gentoo to /mnt/gentoo."
info "Your partitions must be formatted and mounted BEFORE continuing."
echo ""
echo "Here are some partition examples:"
echo "  Mount commands (UEFI):"
echo ""
echo "    mount /dev/sda2 /mnt/gentoo --mkdir"
echo "    mount /dev/sda1 /mnt/gentoo/efi --mkdir"
echo ""
echo "  For BIOS/GPT, you MUST have a 1MB BIOS BOOT partition."
echo "  Do NOT format or mount it."
echo ""
echo "  Mount commands (BIOS):"
echo ""
echo "    mount /dev/sda1 /mnt/gentoo --mkdir"
echo ""
warn "If your partitions are NOT yet mounted, press Ctrl+C now,"
warn "mount them, then re-run this script."
echo ""
read -rp "  Press ENTER once your partitions are mounted..."
echo ""

mountpoint -q /mnt/gentoo || die "/mnt/gentoo is not mounted."
info "Root mount point verified."
echo ""

info "============================================================"
info " BOOT MODE & INIT SYSTEM"
info "============================================================"
echo ""

ask "Are you using UEFI or BIOS?"
ask "  1) UEFI  (modern systems, GPT disk)"
ask "  2) BIOS  (legacy / older systems, MBR or GPT disk)"
read -rp "  Choice [1/2]: " BOOT_CHOICE
case "$BOOT_CHOICE" in
    1) BOOT_MODE="uefi" ;;
    2) BOOT_MODE="bios" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

if [ "$BOOT_MODE" = "uefi" ]; then
    mountpoint -q /mnt/gentoo/efi || die "/mnt/gentoo/efi is not mounted. Mount your EFI partition and re-run."
    info "UEFI mode selected. EFI mount verified."
else
    info "BIOS mode selected."
    echo ""
    ask "Enter the disk to install GRUB to (e.g. /dev/sda, /dev/vda, /dev/nvme0n1)."
    ask "This should be the whole disk, NOT a partition."
    read -rp "  Install disk: " GRUB_DISK
    [ -z "$GRUB_DISK" ] && die "Disk cannot be empty."
    [ -b "$GRUB_DISK" ] || die "'$GRUB_DISK' is not a valid block device."
    info "GRUB will be installed to: $GRUB_DISK"
fi
echo ""

ask "OpenRC or systemd?"
ask "  1) OpenRC  (Gentoo's native init, lightweight)"
ask "  2) systemd (used by most other distros)"
read -rp "  Choice [1/2]: " INIT_CHOICE
case "$INIT_CHOICE" in
    1) INIT_SYSTEM="openrc" ;;
    2) INIT_SYSTEM="systemd" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

echo ""

ask "Which C library do you want?"
ask "  1) glibc"
ask "  2) musl"
read -rp "  Choice [1/2]: " LIBC_CHOICE

case "$LIBC_CHOICE" in
    1) LIBC="glibc" ;;
    2) LIBC="musl" ;;
    *) die "Invalid choice. Enter 1 or 2." ;;
esac
echo ""

ask "Do you want to enable binary support (binpackages)? [y/N]"
read -rp "  Choice [y/N]: " BIN_CHOICE
case "$BIN_CHOICE" in
    [yY][eE][sS]|[yY])
        USE_BINPKG="yes"
        if [ "$LIBC" = "musl" ]; then
            USE_BINPKG_V3="no"
            info "The x86-64-v3 binhost is unavailable for musl; using the standard musl binhost."
        else
            ask "Do you also want to use the x86-64-v3 binary repository?"
            ask "  This provides optimized packages for newer CPUs."
            ask "  Choose 'n' for the standard x86-64 repository (works on older/any CPUs)."
            read -rp "  Choice [y/N]: " BIN_V3_CHOICE
            case "$BIN_V3_CHOICE" in
                [yY][eE][sS]|[yY]) USE_BINPKG_V3="yes" ;;
                *)                 USE_BINPKG_V3="no"  ;;
            esac
        fi
        ;;
    *)
        USE_BINPKG="no"
        USE_BINPKG_V3="no"
        ;;
esac


info "Selected: boot=$BOOT_MODE  init=$INIT_SYSTEM  libc=$LIBC  binpkg=$USE_BINPKG  v3=$USE_BINPKG_V3"
echo ""

info "============================================================"
info " SYSTEM CONFIGURATION"
info "============================================================"
echo ""

ask "Enter a hostname for your new system."
ask "This is the name your machine will go by on the network (e.g. 'gentoo-desktop')."
read -rp "  Hostname: " NEW_HOSTNAME
[ -z "$NEW_HOSTNAME" ] && die "Hostname cannot be empty."
echo ""

ask "Enter your locale (press ENTER to accept the default: en_US.UTF-8)."
read -rp "  Locale: " LOCALE
LOCALE="${LOCALE:-en_US.UTF-8}"
echo ""

info "Configuration summary:"
echo "    Boot mode : $BOOT_MODE"
echo "    Init      : $INIT_SYSTEM"
echo "    Binpkg    : $USE_BINPKG"
echo "    Binpkg v3 : $USE_BINPKG_V3"
echo "    Hostname  : $NEW_HOSTNAME"
echo "    Locale    : $LOCALE"
echo ""
read -rp "  Press ENTER to continue..."
echo ""

info "============================================================"
info " STAGE3 DOWNLOAD"
info "============================================================"
echo ""
info "Opening the Gentoo downloads page in the Links browser."

if [ "$LIBC" = "musl" ]; then
    if [ "$INIT_SYSTEM" = "openrc" ]; then
        STAGE3_PATTERN="stage3-amd64-musl-openrc-*.tar.xz"
    else
        STAGE3_PATTERN="stage3-amd64-musl-systemd-*.tar.xz"
    fi
else
    if [ "$INIT_SYSTEM" = "openrc" ]; then
        STAGE3_PATTERN="stage3-amd64-desktop-openrc-*.tar.xz"
    else
        STAGE3_PATTERN="stage3-amd64-desktop-systemd-*.tar.xz"
    fi
fi

info "Download the matching stage3:"
info "  $STAGE3_PATTERN"

warn "When the download finishes, press 'q' to quit Links."
echo ""
read -rp "  Press ENTER to open Links..."
echo ""

cd /mnt/gentoo

if [ "$LIBC" = "musl" ]; then
    links "https://www.gentoo.org/downloads/amd64/#stages-advanced"
else
    links "https://www.gentoo.org/downloads/amd64/#stages"
fi

echo ""
TARBALL=$(find /mnt/gentoo -maxdepth 1 -type f -name "$STAGE3_PATTERN" -print -quit)
[ -z "$TARBALL" ] && die "No matching stage3 found: $STAGE3_PATTERN"

info "Found: $(basename "$TARBALL")"
info "Extracting..."
tar xpf "$TARBALL" --xattrs-include='*.*' --numeric-owner -C /mnt/gentoo 2>/dev/null || tar xpf "$TARBALL" --xattrs-include='*.*' --numeric-owner -C /mnt/gentoo
rm -f "$TARBALL"
info "Stage3 extracted."
echo ""

mkdir -p /mnt/gentoo/etc/portage/package.use
mkdir -p /mnt/gentoo/etc/portage/binrepos.conf
MAKE_CONF=/mnt/gentoo/etc/portage/make.conf

if [ "$BOOT_MODE" = "uefi" ]; then
    cat >> "$MAKE_CONF" <<'EOF'

GRUB_PLATFORMS="efi-64"
EOF
else
    cat >> "$MAKE_CONF" <<'EOF'

GRUB_PLATFORMS="pc"
EOF
fi

if [ "$LIBC" = "musl" ]; then
    cat >> "$MAKE_CONF" <<'EOF'
USE="X wayland pipewire sound-server pulseaudio networkmanager seatd -elogind"
EOF
fi

if [ "$USE_BINPKG" = "yes" ]; then
    if [ "$LIBC" = "musl" ]; then
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64_musl
location = /var/cache/binhost/gentoo
EOF
    elif [ "$USE_BINPKG_V3" = "yes" ]; then
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
priority = 9998
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64
location = /var/cache/binhost/gentoo

[gentoo-v3]
priority = 9999
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64-v3
location = /var/cache/binhost/gentoo
EOF
    else
        cat > /mnt/gentoo/etc/portage/binrepos.conf/gentoo.conf <<'EOF'
[gentoo]
sync-uri = https://distfiles.gentoo.org/releases/amd64/binpackages/23.0/x86-64
location = /var/cache/binhost/gentoo
EOF
    fi
fi

# Optional settings passed by the graphical installer.
if [ -n "${YAGIS_TIMEZONE:-}" ]; then
    [[ "$YAGIS_TIMEZONE" =~ ^[a-zA-Z0-9_+-]+(/[a-zA-Z0-9_+-]+)*$ ]] ||
        die "Invalid timezone: $YAGIS_TIMEZONE"
    [ -f "/mnt/gentoo/usr/share/zoneinfo/$YAGIS_TIMEZONE" ] ||
        die "Timezone missing from Stage 3: $YAGIS_TIMEZONE"
    ln -sfn "../usr/share/zoneinfo/$YAGIS_TIMEZONE" /mnt/gentoo/etc/localtime
    printf '%s\n' "$YAGIS_TIMEZONE" > /mnt/gentoo/etc/timezone
    info "Timezone set to $YAGIS_TIMEZONE."
fi

if [ -n "${YAGIS_MAKE_CONF_APPEND:-}" ]; then
    echo >> "$MAKE_CONF"
    printf '%s\n' "$YAGIS_MAKE_CONF_APPEND" >> "$MAKE_CONF"
    info "Additional make.conf lines appended."
fi

cat > /mnt/gentoo/etc/portage/package.use/installkernel <<'EOF'
sys-kernel/installkernel grub dracut
EOF

cat > /mnt/gentoo/etc/portage/package.use/networkmanager <<'EOF'
net-misc/networkmanager wifi
net-wireless/wpa_supplicant dbus
EOF

echo "$NEW_HOSTNAME" > /mnt/gentoo/etc/hostname
echo "hostname=\"$NEW_HOSTNAME\"" > /mnt/gentoo/etc/conf.d/hostname
cat > /mnt/gentoo/etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${NEW_HOSTNAME}.localdomain ${NEW_HOSTNAME}
EOF

info "Hostname written to /mnt/gentoo/etc/hostname: $NEW_HOSTNAME"
echo ""

cp --dereference /etc/resolv.conf /mnt/gentoo/etc/resolv.conf
genfstab -U /mnt/gentoo > /mnt/gentoo/etc/fstab

echo
info "/etc/fstab:"
cat /mnt/gentoo/etc/fstab

cp --dereference /etc/resolv.conf /mnt/gentoo/etc/resolv.conf
mount --types proc /proc /mnt/gentoo/proc
mount --rbind /sys /mnt/gentoo/sys
mount --make-rslave /mnt/gentoo/sys
mount --rbind /dev /mnt/gentoo/dev
mount --make-rslave /mnt/gentoo/dev
mount --bind /run /mnt/gentoo/run
mount --make-slave /mnt/gentoo/run

cat > /mnt/gentoo/root/chroot-install.sh <<CHROOT
#!/bin/bash
set -e
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

BOOT_MODE="$BOOT_MODE"
INIT_SYSTEM="$INIT_SYSTEM"
USE_BINPKG="$USE_BINPKG"
USE_BINPKG_V3="$USE_BINPKG_V3"
NEW_HOSTNAME="$NEW_HOSTNAME"
LIBC="$LIBC"
LOCALE="$LOCALE"
GRUB_DISK="$GRUB_DISK"

info() { echo -e "\033[0;32m[CHROOT]\033[0m \$*"; }; warn() { echo -e "\033[1;33m[WARN]\033[0m \$*"; }; die() { echo -e "\033[0;31m[FAIL]\033[0m \$*"; exit 1; }

info "Updating Portage..."
emerge-webrsync -q
emerge --sync -q

info "Selecting desktop/\${INIT_SYSTEM} profile..."

if [ "\${LIBC}" = "musl" ]; then
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        PROFILE_NUM=\$(eselect profile list | grep -E 'default/linux/amd64/23\.0/musl[[:space:]]' | head -n1 | awk -F'[][]' '{print \$2}')
    else
        PROFILE_NUM=\$(eselect profile list | grep -E 'default/linux/amd64/23\.0/musl/systemd[[:space:]]' | head -n1 | awk -F'[][]' '{print \$2}')
    fi
else
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        PROFILE_NUM=\$(eselect profile list | grep -E 'desktop[[:space:]]' | grep -v systemd | grep -v gnome | grep -v kde | head -n1 | awk -F'[][]' '{print \$2}')
    else
        PROFILE_NUM=\$(eselect profile list | grep -E 'desktop.*systemd' | grep -v gnome | grep -v kde | head -n1 | awk -F'[][]' '{print \$2}')
    fi
fi

[ -z "\$PROFILE_NUM" ] && {
    warn "Could not auto-detect profile. Available profiles:"
    eselect profile list
    die "Set the profile manually with: eselect profile set <number>"
}

info "Setting profile \${PROFILE_NUM}..."
eselect profile set "\${PROFILE_NUM}"
eselect profile show

if [ "\${USE_BINPKG}" = "yes" ]; then
    info "Initialising binary package keyring..."
    getuto -q 2>/dev/null || getuto
fi

if [ "\${LIBC}" = "musl" ]; then
    info "Configuring musl locale..."
    echo 'LANG=C.UTF-8' > /etc/locale.conf
    echo 'export LANG=C.UTF-8' > /etc/env.d/02locale
    env-update
    source /etc/profile
else
    info "Configuring locale: \${LOCALE}"
    echo "\${LOCALE} UTF-8" >> /etc/locale.gen
    locale-gen 2>/dev/null
    LOCALE_NUM=\$(eselect locale list | grep "\${LOCALE}" | head -n1 | awk -F'[][]' '{print \$2}')
    [ -n "\$LOCALE_NUM" ] && eselect locale set "\$LOCALE_NUM"
    env-update && source /etc/profile
fi

emerge --ask=n app-portage/cpuid2cpuflags
mkdir -p /etc/portage/package.use
echo "*/* \$(cpuid2cpuflags)" > /etc/portage/package.use/00cpu-flags
info "CPU flags written to /etc/portage/package.use/00cpu-flags:"
cat /etc/portage/package.use/00cpu-flags

echo 'ACCEPT_LICENSE="*"' >> /etc/portage/make.conf

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-kernel/linux-firmware
    emerge -q --ask=n sys-firmware/sof-firmware || warn "sof-firmware not available, skipping."
else
    emerge --ask=n sys-kernel/linux-firmware
    emerge --ask=n sys-firmware/sof-firmware || warn "sof-firmware not available, skipping."
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-kernel/installkernel
else
    emerge --ask=n sys-kernel/installkernel
fi

info "Configuring dracut..."
mkdir -p /etc/dracut.conf.d
ROOT_UUID=\$(findmnt -n -o UUID /)
cat > /etc/dracut.conf.d/00-installkernel.conf <<EOF
kernel_cmdline=" root=UUID=\${ROOT_UUID} "
EOF

if [ "\${LIBC}" = "musl" ]; then
    if [ "\${INIT_SYSTEM}" = "openrc" ]; then
        echo 'sys-auth/pam_xdg ~amd64' > /etc/portage/package.accept_keywords/pam
        emerge -q --ask=n sys-apps/dbus pam_xdg
        echo 'session    optional    pam_xdg.so' >> /etc/pam.d/system-login
        rc-update add dbus default
    fi
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    info "Installing gentoo-kernel-bin..."
    emerge -q --ask=n sys-kernel/gentoo-kernel-bin
else
    info "Installing gentoo-kernel-bin..."
    emerge --ask=n sys-kernel/gentoo-kernel-bin
fi

info "Installing NetworkManager..."

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n net-misc/networkmanager
else
    emerge --ask=n net-misc/networkmanager
fi

if [ "\${INIT_SYSTEM}" = "openrc" ]; then
    rc-update add NetworkManager default
else
    systemctl enable NetworkManager
fi

if [ "\${INIT_SYSTEM}" = "openrc" ]; then
    info "Installing syslog-ng and cronie..."

    if [ "\${USE_BINPKG}" = "yes" ]; then
        emerge -q --ask=n app-admin/syslog-ng sys-process/cronie
    else
        emerge --ask=n app-admin/syslog-ng sys-process/cronie
    fi

    rc-update add syslog-ng default
    rc-update add cronie default
fi

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n app-admin/sudo app-editors/vim
else
    emerge --ask=n app-admin/sudo app-editors/vim
fi

info "Installing GRUB..."

if [ "\${USE_BINPKG}" = "yes" ]; then
    emerge -q --ask=n sys-boot/grub --noreplace
else
    emerge --ask=n sys-boot/grub --noreplace
fi

if [ "\${BOOT_MODE}" = "uefi" ]; then
    info "Running grub-install (UEFI)..."
    grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=Gentoo
else
    info "Running grub-install (BIOS) to \${GRUB_DISK}..."
    grub-install "\${GRUB_DISK}"
fi

info "Generating grub.cfg..."
grub-mkconfig -o /boot/grub/grub.cfg

if [ "\${INIT_SYSTEM}" = "systemd" ]; then
    info "Running systemd patches..."
    systemd-firstboot --hostname="\${NEW_HOSTNAME}" --locale="\${LOCALE}"
    systemd-machine-id-setup
fi

echo ""
info "============================================================"
info " Set the ROOT password:"
info "============================================================"
passwd

echo ""
echo -e "\${CYAN}[INPUT]\${NC} Would you like to create a new user? (y/n)"
read -rp "  Choice: " CREATE_USER

if [ "\${CREATE_USER}" = "y" ]; then
    echo -e "\${CYAN}[INPUT]\${NC} Enter the new username:"
    read -rp "  Username: " NEW_USER

    if [ -z "\${NEW_USER}" ]; then
        warn "No username entered,skipping user creation."
    else
        useradd -m -G wheel,audio,video -s /bin/bash "\${NEW_USER}"
        info "User '\${NEW_USER}' created and added to: wheel, audio, video."
        info "Set a password for '\${NEW_USER}':"
        passwd "\${NEW_USER}"

        mkdir -p /etc/sudoers.d
        echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
        chmod 0440 /etc/sudoers.d/10-wheel

        info "User setup complete."
    fi
else
    info "Skipping user creation."
fi

echo ""
info "============================================================"
info " Installation complete!"
info "============================================================"
info " Exit the chroot and reboot:"
info ""
info "    exit"
info "    umount -R /mnt/gentoo"
info "    reboot"
info "============================================================"
CHROOT

chmod +x /mnt/gentoo/root/chroot-install.sh

info "============================================================"
info " ENTERING CHROOT"
info "============================================================"
echo ""

arch-chroot /mnt/gentoo /bin/bash /root/chroot-install.sh

info "============================================================"
info " CLEANUP"
info "============================================================"

rm -f /mnt/gentoo/root/chroot-install.sh

if [ "${YAGIS_KEEP_MOUNTED:-}" != yes ]; then
    info "Unmounting filesystems..."
    umount -R /mnt/gentoo 2>/dev/null
fi

echo ""
info "============================================================"
info " All done! Remove your installation media and reboot."
info "============================================================"
YAGIS_BACKEND

cat > "$bundle_dir/installer-ui.py" <<'YAGIS_GUI'
"""Fullscreen GTK frontend for the original YAGIS shell installer."""

import ctypes
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import traceback

GTK4 = sys.argv[1] == "4"
DIRECTORY = Path(__file__).resolve().parent

try:
    if "--check" in sys.argv[2:]:
        ctypes.CDLL("libgtk-4.so.1" if GTK4 else "libgtk-3.so.0")
        ctypes.CDLL("libvte-2.91-gtk4.so.0" if GTK4 else "libvte-2.91.so.0")
    import gi

    gi.require_version("Gtk", "4.0" if GTK4 else "3.0")
    gi.require_version("Gdk", "4.0" if GTK4 else "3.0")
    gi.require_version("Vte", "3.91" if GTK4 else "2.91")
    from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Gtk, Vte
except (ImportError, OSError, ValueError) as error:
    sys.exit(f"GTK {sys.argv[1]} runtime check failed: {error}")

if "--check" in sys.argv[2:]:
    sys.exit(0)

CSS = """
.shell { background: #f1edf8; color: #281e3a; }
.shell.dark { background: #191523; color: #f4edff; }
.sidebar { background: #34244f; color: #faf4ff; padding: 28px 24px; }
.brand { font-size: 24px; font-weight: bold; }
.sidebar-note { color: #ddd0ef; }
.content { padding: 24px 32px; }
.title { font-size: 34px; font-weight: bold; }
.section { font-size: 17px; font-weight: bold; }
.card { background: #fffcff; border: 1px solid #ded1ed;
        border-radius: 14px; padding: 16px 20px; }
.dark .card { background: #251e32; border-color: #49395e; }
.primary { background: #6a429f; color: white; border-radius: 8px; padding: 7px 16px; }
.error { color: #a32150; }
.dark .error { color: #ff9fbc; }
"""


def add(box, child, expand=False):
    if GTK4:
        if box.get_orientation() == Gtk.Orientation.VERTICAL:
            child.set_vexpand(expand)
        else:
            child.set_hexpand(expand)
        box.append(child)
    else:
        box.pack_start(child, expand, expand, 0)


def set_child(parent, child):
    if GTK4:
        parent.set_child(child)
    else:
        parent.add(child)


def style(widget, name):
    widget.get_style_context().add_class(name)


def label(text, css=None):
    widget = Gtk.Label(label=text, xalign=0)
    widget.set_line_wrap(True) if not GTK4 else widget.set_wrap(True)
    if css:
        style(widget, css)
    return widget


def column(spacing=10):
    return Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=spacing)


def choice(*items):
    widget = Gtk.ComboBoxText()
    for item in items:
        widget.append_text(item)
    widget.set_active(0)
    return widget


class Installer:
    def __init__(self, app):
        self.running = False
        self.in_chroot = False
        self.target_mounted = False
        self.result = None
        self.result_detail = ""
        self.diagnostics = tempfile.TemporaryDirectory(prefix="yagis-install-")
        self.error_file = Path(self.diagnostics.name) / "error"
        self.window = Gtk.ApplicationWindow(application=app, title="YAGIS · Gentoo installer")
        self.window.connect("close-request" if GTK4 else "delete-event", self.close_requested)
        self.shell = Gtk.Box(spacing=0)
        style(self.shell, "shell")
        set_child(self.window, self.shell)

        sidebar = column(14)
        style(sidebar, "sidebar")
        sidebar.set_size_request(215, -1)
        add(self.shell, sidebar)
        # Official Gentoo signet, © Gentoo Foundation and Lennart Andre Rolland.
        # CC BY-SA 2.5 · https://www.gentoo.org/inside-gentoo/artwork/gentoo-logo.html
        artwork = GdkPixbuf.Pixbuf.new_from_file_at_scale(
            str(DIRECTORY / "gentoo-signet.svg"), 88, 88, True
        )
        if GTK4:
            logo = Gtk.Image.new_from_paintable(Gdk.Texture.new_for_pixbuf(artwork))
            logo.set_pixel_size(88)
            logo.set_halign(Gtk.Align.CENTER)
        else:
            logo = Gtk.Image.new_from_pixbuf(artwork)
        logo.set_tooltip_text("Gentoo Linux · gentoo.org")
        add(sidebar, logo)
        add(sidebar, label("YAGIS", "brand"))
        add(sidebar, label("Gentoo Linux installer", "sidebar-note"))
        self.stage = label("Configure installation", "section")
        add(sidebar, self.stage)
        add(sidebar, Gtk.Box(), True)
        theme = Gtk.ToggleButton(label="Dark mode")
        theme.connect("toggled", self.set_theme)
        add(sidebar, theme)
        self.close = Gtk.Button(label="Exit installer")
        self.close.connect("clicked", lambda *_: self.window.close())
        add(sidebar, self.close)

        self.pages = Gtk.Stack()
        add(self.shell, self.pages, True)
        self.build_setup()
        self.build_advanced()
        self.build_partition()
        self.build_console()
        theme.set_active(True)

        self.window.fullscreen()
        if not GTK4:
            self.window.show_all()
        self.update_options()
        self.update_make_conf()
        self.window.present()

    def build_setup(self):
        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.pages.add_named(scroll, "setup")
        body = column(14)
        style(body, "content")
        if GTK4:
            scroll.set_child(body)
        else:
            scroll.add_with_viewport(body)
        add(body, label("Install Gentoo", "title"))
        add(body, label("Choose your system settings and verify the target mounts."))

        mounts = self.card(body, "Target & boot")
        add(mounts, label("Format and mount your partitions before continuing."))
        add(mounts, label("Root  /mnt/gentoo     ·     UEFI  /mnt/gentoo/efi"))
        self.ready = Gtk.CheckButton(label="My target partitions are mounted")
        add(mounts, self.ready)
        partition = Gtk.Button(label="Open partitioning terminal")
        partition.connect("clicked", self.open_partition)
        add(mounts, partition)
        self.boot = choice("UEFI", "BIOS")
        self.row(mounts, "Boot mode", self.boot)
        self.disk = Gtk.Entry(placeholder_text="/dev/sda")
        self.disk_row = self.row(mounts, "GRUB disk", self.disk)
        self.bios_note = label("Use the whole disk. BIOS/GPT requires an unformatted, unmounted 1 MB BIOS boot partition.")
        add(mounts, self.bios_note)

        packages = self.card(body, "Base system & packages")
        self.init = choice("OpenRC", "systemd")
        self.libc = choice("glibc", "musl")
        self.row(packages, "Init system", self.init)
        self.row(packages, "C library", self.libc)
        self.binary = Gtk.CheckButton(label="Enable binary packages")
        self.optimized = Gtk.CheckButton(label="Use x86-64-v3 binary packages on compatible CPUs")
        add(packages, self.binary)
        add(packages, self.optimized)
        self.boot.connect("changed", self.update_options)
        self.libc.connect("changed", self.update_options)
        self.binary.connect("toggled", self.update_options)

        identity = self.card(body, "System identity")
        self.hostname = Gtk.Entry(text="gentoo")
        self.locale = Gtk.Entry(placeholder_text="en_US.UTF-8")
        self.row(identity, "Hostname", self.hostname)
        self.row(identity, "Locale", self.locale)

        add(body, label("The next screen opens Links for the Stage 3 download and handles passwords and optional user creation."))
        self.error = label("", "error")
        add(body, self.error)
        install = Gtk.Button(label="Continue")
        style(install, "primary")
        install.set_halign(Gtk.Align.END)
        install.connect("clicked", self.review_setup)
        add(body, install)

    def build_advanced(self):
        body = column(14)
        style(body, "content")
        self.pages.add_named(body, "advanced")
        add(body, label("Timezone & Portage", "title"))
        zone = self.card(body, "Timezone")
        self.timezone = Gtk.Entry(text="Europe/Amsterdam")
        self.row(zone, "Timezone", self.timezone)
        add(zone, label("Enter an IANA timezone such as Europe/Amsterdam or Etc/UTC. Leave blank to use the Stage 3 default."))

        portage = self.card(body, "Portage")
        self.add_make_conf = Gtk.CheckButton(label="Append custom make.conf lines")
        add(portage, self.add_make_conf)
        self.make_conf_options = column(8)
        add(portage, self.make_conf_options)
        add(self.make_conf_options, label("These lines will be appended to /etc/portage/make.conf before the chroot install."))
        self.add_make_conf.connect("toggled", self.update_make_conf)
        self.make_conf = Gtk.TextView(monospace=True)
        self.make_conf.get_buffer().set_text('''#MAKEOPTS="-j14 -l14"
#USE="X wayland pipewire sound-server pulseaudio networkmanager"

FEATURES="${FEATURES} getbinpkg binpkg-request-signature parallel-install parallel-fetch -merge-wait"
EMERGE_DEFAULT_OPTS="--keep-going"
#EMERGE_DEFAULT_OPTS="--jobs=14 --load-average=14 --keep-going"''')
        editor = Gtk.ScrolledWindow()
        editor.set_min_content_height(120)
        set_child(editor, self.make_conf)
        add(self.make_conf_options, editor, True)

        self.advanced_error = label("", "error")
        add(body, self.advanced_error)
        actions = Gtk.Box(spacing=10)
        back = Gtk.Button(label="Back")
        back.connect("clicked", lambda *_: self.show_setup())
        add(actions, back)
        install = Gtk.Button(label="Continue to Stage 3")
        style(install, "primary")
        install.connect("clicked", self.start)
        add(actions, install)
        add(body, actions)

    def build_partition(self):
        body = column(12)
        style(body, "content")
        self.pages.add_named(body, "partition")
        heading = Gtk.Box(spacing=12)
        add(heading, label("Partition & mount", "title"), True)
        back = Gtk.Button(label="Back to setup")
        back.connect("clicked", lambda *_: self.show_setup())
        add(heading, back)
        add(body, heading)

        panels = Gtk.Box(spacing=14)
        add(body, panels, True)
        self.partition_terminal = Vte.Terminal()
        self.partition_terminal.set_scrollback_lines(2000)
        self.partition_terminal.connect("child-exited", self.partition_exited)
        scroll = Gtk.ScrolledWindow()
        set_child(scroll, self.partition_terminal)
        add(panels, scroll, True)

        guide_scroll = Gtk.ScrolledWindow()
        guide_scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        guide_scroll.set_size_request(280, -1)
        guide = column(12)
        style(guide, "card")
        set_child(guide_scroll, guide)
        add(panels, guide_scroll)
        for text, css in (
            ("Prepare the target disk", "section"),
            ("1. Run lsblk -f to identify the target disk. Partitioning and formatting can erase data.", None),
            ("2. Open the whole target disk with cfdisk /dev/sdX. Replace the example device names with your own.", None),
            ("UEFI on GPT", "section"),
            ("Create an EFI System Partition and a Linux root partition. Format a new EFI partition as FAT32 and the root partition with your chosen filesystem.", None),
            ("Example mounts:\nmount /dev/sda2 /mnt/gentoo --mkdir\nmount /dev/sda1 /mnt/gentoo/efi --mkdir", None),
            ("BIOS", "section"),
            ("On GPT, reserve a 1 MiB BIOS boot partition and leave it unformatted and unmounted. Format your Linux root partition, then mount it.", None),
            ("Example mount:\nmount /dev/sda1 /mnt/gentoo --mkdir", None),
            ("3. Check findmnt -R /mnt/gentoo, then return to setup and confirm the mounts.", None),
        ):
            add(guide, label(text, css))
        self.partition_running = False
        self.partition_status = label("")
        add(body, self.partition_status)

    def show_setup(self):
        self.stage.set_text("Configure installation")
        self.pages.set_visible_child_name("setup")

    def open_partition(self, *_):
        self.stage.set_text("Partition & mount")
        self.pages.set_visible_child_name("partition")
        self.partition_terminal.grab_focus()
        if self.partition_running:
            return
        self.partition_running = True
        self.partition_status.set_text("Root shell on the live system")
        self.partition_terminal.spawn_async(
            Vte.PtyFlags.DEFAULT, "/", ["/bin/bash", "--noprofile", "--norc", "-i"],
            None, GLib.SpawnFlags.DEFAULT, None, None, -1, None,
            self.partition_spawned, None,
        )

    def partition_spawned(self, terminal, pid, error, _):
        if error:
            self.partition_running = False
            self.partition_status.set_text(f"Could not open the terminal: {error.message}")

    def partition_exited(self, *_):
        self.partition_running = False
        self.partition_status.set_text("Shell closed. Return to setup to continue.")

    def review_setup(self, *_):
        try:
            self.answers()
        except ValueError as error:
            self.error.set_text(str(error))
            return
        self.error.set_text("")
        self.stage.set_text("Timezone & Portage")
        self.pages.set_visible_child_name("advanced")

    def update_make_conf(self, *_):
        self.make_conf_options.set_visible(self.add_make_conf.get_active())

    def extra_settings(self):
        timezone = self.timezone.get_text().strip()
        if timezone:
            parts = timezone.split("/")
            if any(not re.fullmatch(r"[a-zA-Z0-9_+-]+", part) for part in parts):
                raise ValueError("Enter a timezone such as Europe/Amsterdam or Etc/UTC.")
            if not (Path("/usr/share/zoneinfo") / timezone).is_file():
                raise ValueError("Timezone was not found on the live system.")
        lines = ""
        if self.add_make_conf.get_active():
            buffer = self.make_conf.get_buffer()
            lines = buffer.get_text(buffer.get_start_iter(), buffer.get_end_iter(), True)
        if len(lines.encode()) > 32768:
            raise ValueError("Keep the extra make.conf lines under 32 KiB.")
        return [f"YAGIS_TIMEZONE={timezone}", f"YAGIS_MAKE_CONF_APPEND={lines}"]

    def build_console(self):
        body = column(12)
        style(body, "content")
        self.pages.add_named(body, "console")
        heading = Gtk.Box(spacing=12)
        self.console_title = label("Installation console", "title")
        add(heading, self.console_title, True)
        self.result_button = Gtk.Button(label="Installation options")
        self.result_button.connect("clicked", lambda *_: self.show_result())
        self.result_button.set_sensitive(False)
        add(heading, self.result_button)
        add(body, heading)
        self.status = label("Follow the prompts below. Download the matching Stage 3 into /mnt/gentoo, then press q to leave Links.")
        add(body, self.status)
        self.terminal = Vte.Terminal()
        self.terminal.set_scrollback_lines(10000)
        self.terminal.connect("child-exited", self.finished)
        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        set_child(scroll, self.terminal)
        add(body, scroll, True)

    def card(self, body, title, expand=False):
        card = column(8)
        style(card, "card")
        add(body, card, expand)
        add(card, label(title, "section"))
        return card

    def row(self, card, title, widget):
        row = Gtk.Box(spacing=10)
        caption = label(title)
        caption.set_size_request(125, -1)
        caption.set_mnemonic_widget(widget)
        add(row, caption)
        add(row, widget, True)
        add(card, row)
        return row

    def set_theme(self, button):
        dark = button.get_active()
        context = self.shell.get_style_context()
        if dark:
            context.add_class("dark")
        else:
            context.remove_class("dark")
        Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", dark)
        foreground, background = Gdk.RGBA(), Gdk.RGBA()
        foreground.parse("#f4edff" if dark else "#20172d")
        background.parse("#100d17" if dark else "#fffbff")
        self.terminal.set_colors(foreground, background, [])
        self.partition_terminal.set_colors(foreground, background, [])

    def update_options(self, *_):
        bios = self.boot.get_active() == 1
        self.disk_row.set_visible(bios)
        self.bios_note.set_visible(bios)
        self.optimized.set_visible(self.binary.get_active() and self.libc.get_active() == 0)

    def answers(self):
        for command in ("arch-chroot", "genfstab", "links", "mountpoint"):
            if not shutil.which(command):
                raise ValueError(f"Required live-system command is missing: {command}")
        if not self.ready.get_active():
            raise ValueError("Confirm that your target partitions are mounted.")
        bios = self.boot.get_active() == 1
        mounts = ["/mnt/gentoo"] if bios else ["/mnt/gentoo", "/mnt/gentoo/efi"]
        for mount in mounts:
            if subprocess.run(["mountpoint", "-q", mount]).returncode:
                raise ValueError(f"Mount {mount} before continuing.")
        answers = ["", "2" if bios else "1"]
        if bios:
            disk = self.disk.get_text().strip()
            try:
                is_block = stat.S_ISBLK(os.stat(disk).st_mode)
            except OSError:
                is_block = False
            if not is_block or not re.fullmatch(r"/dev/[a-zA-Z0-9._/+:-]+", disk):
                raise ValueError("Enter a valid block device under /dev for GRUB.")
            answers.append(disk)
        glibc = self.libc.get_active() == 0
        binary = self.binary.get_active()
        answers += [str(self.init.get_active() + 1), "1" if glibc else "2", "y" if binary else "n"]
        if binary and glibc:
            answers.append("y" if self.optimized.get_active() else "n")

        hostname = self.hostname.get_text().strip()
        locale = self.locale.get_text().strip()
        # The shell installer interpolates these values into a generated script.
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}", hostname):
            raise ValueError("Enter a hostname using letters, numbers, dots or hyphens.")
        if locale and not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.@-]{0,127}", locale):
            raise ValueError("Enter a locale such as en_US.UTF-8 or leave it blank.")
        return ("\n".join(answers + [hostname, locale, ""]) + "\n").encode()

    def start(self, *_):
        try:
            answers = self.answers()
            settings = self.extra_settings()
        except ValueError as error:
            self.advanced_error.set_text(str(error))
            return
        self.error_file.unlink(missing_ok=True)
        settings += [f"YAGIS_ERROR_FILE={self.error_file}", "YAGIS_KEEP_MOUNTED=yes"]
        self.result = None
        self.result_button.set_sensitive(False)
        self.running = True
        self.close.set_sensitive(False)
        self.set_console_title("Installation console")
        self.status.set_text("Follow the prompts below. Download the matching Stage 3 into /mnt/gentoo, then press q to leave Links.")
        self.terminal.reset(True, True)
        self.pages.set_visible_child_name("console")
        self.terminal.grab_focus()
        self.terminal.spawn_async(
            Vte.PtyFlags.DEFAULT, str(DIRECTORY), [str(DIRECTORY / "gentoo-install.sh")],
            settings, GLib.SpawnFlags.DEFAULT, None, None, -1, None,
            self.spawned, answers,
        )

    def spawned(self, terminal, pid, error, answers):
        if error:
            self.finish_install(False, f"Could not launch the installer: {error.message}")
            return
        terminal.feed_child(answers)

    def set_console_title(self, title):
        self.stage.set_text(title)
        self.console_title.set_text(title)

    def finished(self, terminal, status):
        code = os.waitstatus_to_exitcode(status)
        if self.in_chroot:
            self.in_chroot = False
            self.running = False
            self.close.set_sensitive(True)
            self.status.set_text(f"Chroot shell exited with status {code}.")
            self.result_button.set_sensitive(True)
            self.show_result()
            return
        if code == 0:
            self.target_mounted = True
            self.finish_install(True, "Gentoo installation completed.")
            return
        detail = f"Installer exited with status {code}. See the console for details."
        try:
            detail = self.error_file.read_text().strip() or detail
        except OSError:
            pass
        self.finish_install(False, detail)

    def finish_install(self, success, detail):
        self.running = False
        self.close.set_sensitive(True)
        self.result = success
        self.result_detail = detail
        self.set_console_title("Installation completed" if success else "Installation failed")
        self.status.set_text(detail)
        self.result_button.set_sensitive(True)
        self.show_result()

    def show_result(self):
        if self.result is None or self.running:
            return
        title = self.console_title.get_text()
        dialog = Gtk.Dialog(title=title, transient_for=self.window, modal=True)
        box = dialog.get_content_area()
        box.set_spacing(12)
        active = label(self.result_detail)
        active.set_max_width_chars(65)
        active.set_margin_start(18)
        active.set_margin_end(18)
        active.set_margin_top(12)
        add(box, active)
        if self.result:
            dialog.add_button("Enter chroot", 1)
            dialog.add_button("Exit to TTY", 2)
            dialog.add_button("Reboot", 3)
        else:
            read_output = getattr(self.terminal, "get_text_range_format", None)
            if read_output is not None:
                cursor_col, row = self.terminal.get_cursor_position()
                output, _ = read_output(Vte.Format.TEXT, max(0, row - 8), 0, row, cursor_col + 1)
                lines = [line.strip()[:160] for line in (output or "").splitlines() if line.strip()]
                if lines:
                    output_label = label("\n".join(lines[-5:]))
                    output_label.set_max_width_chars(65)
                    output_label.set_selectable(True)
                    output_label.set_margin_start(18)
                    output_label.set_margin_end(18)
                    add(box, output_label)
            note = label("The target may contain a partial installation. Review the console and check your mounts before retrying.")
            note.set_max_width_chars(65)
            note.set_margin_start(18)
            note.set_margin_end(18)
            add(box, note)
            dialog.add_button("Exit installer", 2)
            dialog.add_button("Redo setup", 4)
        dialog.connect("response", self.result_response)
        if not GTK4:
            dialog.show_all()
        dialog.present()

    def result_response(self, dialog, response):
        dialog.destroy()
        if response == 1:
            self.enter_chroot()
        elif response == 2:
            self.window.close()
        elif response == 3 and self.unmount_target():
            if subprocess.run(["reboot"]).returncode == 0:
                self.window.close()
            else:
                self.status.set_text("Reboot failed. You can exit and reboot from the live session.")
        elif response == 4:
            self.result = None
            self.ready.set_active(False)
            self.show_setup()

    def enter_chroot(self):
        self.in_chroot = True
        self.running = True
        self.close.set_sensitive(False)
        self.result_button.set_sensitive(False)
        self.status.set_text("Chroot shell is open. Type exit to return to the completion options.")
        self.terminal.grab_focus()
        self.terminal.spawn_async(
            Vte.PtyFlags.DEFAULT, str(DIRECTORY), ["arch-chroot", "/mnt/gentoo", "/bin/bash"],
            None, GLib.SpawnFlags.SEARCH_PATH, None, None, -1, None,
            self.chroot_spawned, None,
        )

    def chroot_spawned(self, terminal, pid, error, _):
        if error:
            self.in_chroot = False
            self.running = False
            self.close.set_sensitive(True)
            self.result_button.set_sensitive(True)
            self.status.set_text(f"Could not enter the chroot: {error.message}")

    def unmount_target(self):
        if not self.target_mounted:
            return True
        if subprocess.run(["mountpoint", "-q", "/mnt/gentoo"]).returncode == 32:
            self.target_mounted = False
            return True
        result = subprocess.run(["umount", "-R", "/mnt/gentoo"], capture_output=True, text=True)
        if result.returncode:
            detail = result.stderr.strip()
            self.status.set_text(f"Could not unmount the target. {detail}")
            return False
        self.target_mounted = False
        return True

    def close_requested(self, *_):
        return self.running or not self.unmount_target()


def activate(app):
    provider = Gtk.CssProvider()
    provider.load_from_data(CSS.encode())
    if GTK4:
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    else:
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    app.installer = Installer(app)
    app.inhibit(
        app.installer.window,
        Gtk.ApplicationInhibitFlags.IDLE | Gtk.ApplicationInhibitFlags.SUSPEND,
        "Gentoo installation in progress",
    )


if __name__ == "__main__":
    app = Gtk.Application(application_id="org.yagis.Installer", flags=Gio.ApplicationFlags.NON_UNIQUE)
    startup_failed = False

    def start_window(app):
        global startup_failed
        try:
            activate(app)
        except Exception:
            startup_failed = True
            traceback.print_exc()
            app.quit()

    app.connect("activate", start_window)
    status = app.run([sys.argv[0]])
    sys.exit(1 if startup_failed else status)
YAGIS_GUI

cat > "$bundle_dir/gentoo-signet.svg" <<'YAGIS_LOGO'
<?xml version="1.0" encoding="UTF-8" standalone="no"?><!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd"><svg width="100%" height="100%" viewBox="0 0 400 400" version="1.1" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" xml:space="preserve" style="fill-rule:evenodd;clip-rule:evenodd;stroke-linejoin:round;stroke-miterlimit:1.41421;"><g id="Ebene-1"><g id="g5680"><path id="path2973" d="M13.83,315.949c0.043,-16.447 14.024,-39.408 33.889,-60.268c13.276,-13.941 26.759,-26.178 56.15,-51.238c-20.33,-11.156 -51.95,-24.615 -67.815,-42.242c-5.87,-6.522 -16.511,-21.298 -14.447,-41.039c4.206,-40.236 53.869,-101.298 124.46,-114.207c23.488,-4.296 50.455,-1.195 72.65,8.783c69.629,31.304 154.782,109.073 165.259,147.046c3.688,13.366 2.979,34.671 -3.379,46.545c-7.879,14.716 -35.156,44.606 -72.475,75.449c-58.556,48.394 -140.612,100.359 -201.881,109.103c-19.798,2.826 -40.024,-0.121 -54.218,-8.13c-22.209,-12.532 -29.581,-29.262 -32.172,-34.277c-6.891,-13.334 -6.036,-30.228 -6.021,-35.525ZM178.63,131.173c0.756,-9.325 37.321,-0.042 35.011,7.343c-2.437,7.791 -35.879,3.354 -35.011,-7.343Z" style="fill:url(#_Linear1);"/><g id="mid"><path id="path2975" d="M123.659,189.035c-19.242,16.246 -32.036,27.2 -48.075,41.86c-38.626,35.304 -64.871,62.176 -51.34,98.909c15.609,42.374 49.824,40.226 89.947,32.35c103.421,-20.398 273.426,-151.095 264.761,-199.37c-7.012,-39.061 -101.992,-116.721 -158.227,-144.356c-17.569,-8.634 -37.816,-13.099 -58.124,-12.143c-77.327,3.65 -137.715,74.052 -134.63,112.197c3.001,37.11 96.795,69.446 95.688,70.553ZM112.052,59.482c-23.268,25.888 -8.392,75.974 30.195,103.274c45.152,31.945 118.269,37.729 132.819,13.093c27.14,-45.952 -2.493,-94.54 -46.727,-116.214c-43.711,-21.418 -101.783,-16.29 -116.287,-0.153l0,0Z" style="fill:url(#_Linear2);"/><path id="path4976" d="M191.403,161.67c32.666,4.541 60.822,-8.541 65.225,-40.798c3.354,-24.571 -34.25,-51.417 -56.859,-57.608c-18.88,-5.171 -59.869,1.478 -62.633,37.186c-2.872,37.121 35.22,58.573 54.267,61.22ZM175.407,99.931c-21.468,33.258 31.169,43.483 39.228,37.418c34.744,-26.149 -29.77,-52.07 -39.228,-37.418Z" style="fill:url(#_Radial3);"/></g><path id="path2977" d="M156.368,15.122c-37.974,4.001 -45.246,8.889 -79.647,34.916c-11.53,8.723 -32.75,29.948 -38.187,55.128c-2.071,9.59 0.377,17.87 7.283,23.676c22.116,18.593 59.131,33.677 89.498,48.259c8.894,4.271 3.005,12.015 -11.338,24.432c-36.194,31.334 -85.128,69.476 -88.544,98.54c-1.61,13.695 3.079,32.305 19.702,41.828c19.419,11.125 59.729,3.864 86.646,-6.159c39.334,-14.647 91.003,-46.973 132.023,-78.748c42.655,-33.043 82.316,-75.011 84.277,-81.856c2.409,-8.406 2.169,-16.169 -2.48,-25.096c-7.301,-14.017 -17.062,-24.432 -27.542,-36.091c-28.122,-29.647 -57.876,-55.697 -93.475,-75.66c-25.707,-14.416 -48.325,-26.319 -78.216,-23.169ZM212.149,81.588c27.434,13.263 55.606,48.102 -0.245,68.154c-15.187,5.453 -63.352,-13.391 -61.878,-39.107c2.15,-37.987 28.625,-45.242 62.123,-29.047l0,0Z" style="fill:url(#_Radial4);"/></g></g><defs><linearGradient id="_Linear1" x1="0" y1="0" x2="1" y2="0" gradientUnits="userSpaceOnUse" gradientTransform="matrix(244.692,1281.55,-1281.55,244.692,-44.6924,-886.62)"><stop offset="0%" style="stop-color:#fff;stop-opacity:1"/><stop offset="34%" style="stop-color:#fff;stop-opacity:1"/><stop offset="51%" style="stop-color:#bebdf3;stop-opacity:1"/><stop offset="75%" style="stop-color:#867fb7;stop-opacity:1"/><stop offset="87%" style="stop-color:#9f99c7;stop-opacity:1"/><stop offset="100%" style="stop-color:#524c76;stop-opacity:1"/></linearGradient><linearGradient id="_Linear2" x1="0" y1="0" x2="1" y2="0" gradientUnits="userSpaceOnUse" gradientTransform="matrix(-73.9103,-331.394,331.394,-73.9103,256.323,293.128)"><stop offset="0%" style="stop-color:#fff;stop-opacity:1"/><stop offset="34%" style="stop-color:#fff;stop-opacity:1"/><stop offset="51%" style="stop-color:#bebbdb;stop-opacity:1"/><stop offset="75%" style="stop-color:#928bbe;stop-opacity:1"/><stop offset="87%" style="stop-color:#9f99c7;stop-opacity:1"/><stop offset="100%" style="stop-color:#524c76;stop-opacity:1"/></linearGradient><radialGradient id="_Radial3" cx="0" cy="0" r="1" gradientUnits="userSpaceOnUse" gradientTransform="matrix(65.7758,0,0,50.4149,169.619,91.661)"><stop offset="0%" style="stop-color:#fff;stop-opacity:1"/><stop offset="34%" style="stop-color:#fff;stop-opacity:1"/><stop offset="51%" style="stop-color:#bebbdb;stop-opacity:1"/><stop offset="75%" style="stop-color:#928bbe;stop-opacity:1"/><stop offset="87%" style="stop-color:#9f99c7;stop-opacity:1"/><stop offset="100%" style="stop-color:#524c76;stop-opacity:1"/></radialGradient><radialGradient id="_Radial4" cx="0" cy="0" r="1" gradientUnits="userSpaceOnUse" gradientTransform="matrix(-9.01713,572.145,-487.965,-7.68295,19.9686,107.795)"><stop offset="0%" style="stop-color:#fff;stop-opacity:1"/><stop offset="34%" style="stop-color:#fff;stop-opacity:1"/><stop offset="51%" style="stop-color:#bebbdb;stop-opacity:1"/><stop offset="75%" style="stop-color:#928bbe;stop-opacity:1"/><stop offset="87%" style="stop-color:#9f99c7;stop-opacity:1"/><stop offset="100%" style="stop-color:#524c76;stop-opacity:1"/></radialGradient></defs></svg>
YAGIS_LOGO

chmod +x "$bundle_dir/gentoo-install" "$bundle_dir/gentoo-install.sh"
"$bundle_dir/gentoo-install" "$@"
