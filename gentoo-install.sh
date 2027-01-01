#!/usr/bin/env bash
#
# gentoo-install.sh - guided Gentoo installation (amd64, UEFI)
#
#   systemd | LUKS2 | btrfs | 20 GB encrypted swap + hibernation
#   Secure Boot with your own keys (signed boot loader + signed UKI)
#   SELinux (starts permissive) | sway | greetd login screen
#
# Run as root from a UEFI-booted live system, with Secure Boot turned OFF:
#
#   ./gentoo-install.sh            new installation, ERASES the chosen disk
#   ./gentoo-install.sh --resume   continue after a failure, erases nothing
#
set -Eeuo pipefail
umask 022

# ---- things you may want to change ------------------------------------------
SWAP_GIB=${SWAP_GIB:-20}
ESP_GIB=${ESP_GIB:-2}
MIRROR=${MIRROR:-https://distfiles.gentoo.org}
PROFILE=default/linux/amd64/23.0/hardened/selinux/systemd
MNT=/mnt/gentoo
# -----------------------------------------------------------------------------

STATE_DIR=/var/lib/gentoo-installer          # inside the new system

# Primary fingerprints of Gentoo's release keys, as shipped in
# sec-keys/openpgp-keys-gentoo-release.
RELEASE_KEYS="13EBBDBEDE7A12775DFDB1BABB572E0E2D182910
DCD05B71EAB94199527F44ACDB6B8C1F96D8BF6D
EF9538C9E8E64311A52CDEDFA13D0EF1914E7A72
D99EAC7379A850BCE47DA5F29E6438C817072058"

say()  { printf '\n\e[1;32m==>\e[0m \e[1m%s\e[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '\e[1;33m[!]\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m[x]\e[0m %s\n' "$*" >&2; exit 1; }

on_error() {
	local rc=$? line=$1
	warn "Failed at line ${line} (exit code ${rc}): ${BASH_COMMAND}"
	if [[ ${IN_CHROOT:-0} == 0 ]]; then
		warn "Fix the cause, then continue with:  $0 --resume"
	fi
	exit "$rc"
}
trap 'on_error $LINENO' ERR

# =============================================================================
#  Part 1: runs in the live system
# =============================================================================

ask() { # ask VAR "question" "default"
	local reply
	read -rp "    $2${3:+ [$3]}: " reply
	printf -v "$1" '%s' "${reply:-${3:-}}"
}

ask_secret() { # ask_secret VAR "question"
	local a b
	while :; do
		read -rsp "    $2: " a; echo
		read -rsp "    Type it again: " b; echo
		if [[ $a != "$b" ]]; then warn "They do not match, try again."
		elif (( ${#a} < 8 )); then warn "Use at least 8 characters."
		else break; fi
	done
	printf -v "$1" '%s' "$a"
}

preflight() {
	say "Checking this machine"
	[[ $EUID == 0 ]]            || die "Run this as root."
	[[ $(uname -m) == x86_64 ]] || die "This script is for 64-bit x86 PCs only."
	[[ -d /sys/firmware/efi ]]  || die "Not booted in UEFI mode. Disable CSM/Legacy boot and boot the USB stick again."

	local tool missing=()
	for tool in lsblk sfdisk wipefs cryptsetup mkfs.vfat mkfs.btrfs btrfs blkid \
		curl gpg tar xz openssl findmnt udevadm; do
		command -v "$tool" >/dev/null || missing+=("$tool")
	done
	(( ${#missing[@]} == 0 )) || die "Missing tools: ${missing[*]}. Use the Gentoo LiveGUI or minimal ISO."

	curl -fsSI --max-time 20 "$MIRROR/releases/amd64/autobuilds/" >/dev/null \
		|| die "Cannot reach $MIRROR. Connect to the internet first."

	# A wrong clock breaks signature checks in confusing ways.
	local remote now
	remote=$(curl -fsSI --max-time 20 "$MIRROR/" | tr -d '\r' | sed -n 's/^[Dd]ate: //p' | tail -1)
	remote=$(date -d "$remote" +%s 2>/dev/null || echo 0); now=$(date +%s)
	if (( remote > 0 && (now - remote > 300 || remote - now > 300) )); then
		note "The clock is wrong, setting it from the mirror."
		date -s "@$remote" >/dev/null
	fi
	note "OK"
}

choose_disk() {
	say "Disk"
	lsblk -dno NAME,SIZE,MODEL,TRAN,TYPE | awk '$NF=="disk"' | grep -vE '^(zram|loop|ram)' | sed 's/^/    /'
	echo
	ask DISK "Disk to use, for example nvme0n1 or sda" ""
	DISK=/dev/${DISK#/dev/}
	[[ -b $DISK && $(lsblk -dno TYPE "$DISK") =~ ^(disk|loop)$ ]] || die "$DISK is not a whole disk."
}

partition_paths() {
	local p=$DISK
	if [[ $DISK =~ [0-9]$ ]]; then p+=p; fi
	ESP=${p}1 SWAP_PART=${p}2 ROOT_PART=${p}3
}

ask_questions() {
	say "A few questions (press Enter to accept the value in brackets)"
	ask KEYMAP   "Console keyboard layout (us, br-abnt2, de-latin1, ...)" us
	if ! loadkeys "$KEYMAP" 2>/dev/null; then
		warn "Could not load '$KEYMAP' in this live system. Your disk passphrase will be"
		warn "typed with '$KEYMAP' at boot, so avoid characters that move between layouts."
	fi
	ask XKB      "Sway keyboard layout (us, br, de, ...)" us
	ask TIMEZONE "Timezone" UTC
	# Live systems may ship an incomplete timezone list, so only the form is
	# checked here. The new system checks the name itself.
	[[ $TIMEZONE =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || die "Timezone must look like Europe/Amsterdam"
	ask LOCALE   "Language" en_US.UTF-8
	[[ $LOCALE =~ ^[a-z]{2,3}_[A-Z]{2}\.UTF-8$ ]] || die "Language must look like en_US.UTF-8"
	ask HOSTNAME_NEW "Name of this computer" gentoo
	[[ $HOSTNAME_NEW =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,62})$ ]] || die "Invalid computer name."
	ask USERNAME "Your user name" ""
	[[ $USERNAME =~ ^[a-z_][a-z0-9_-]{0,30}$ && $USERNAME != root ]] || die "Invalid user name."
}

confirm_erase() {
	local size mounted
	size=$(lsblk -bdno SIZE "$DISK")
	(( size >= (SWAP_GIB + ESP_GIB + 40) * 1024**3 )) \
		|| die "$DISK is too small, need at least $((SWAP_GIB + ESP_GIB + 40)) GiB."
	mounted=$(lsblk -no MOUNTPOINTS "$DISK" | grep -v '^$' || true)
	[[ -z $mounted ]] || die "$DISK is in use (mounted: ${mounted//$'\n'/ }). Is it the live USB?"

	say "EVERYTHING on this disk will be erased"
	lsblk -o NAME,SIZE,FSTYPE,LABEL,MODEL "$DISK" | sed 's/^/    /'
	echo
	local reply
	read -rp "    Type the disk name (${DISK#/dev/}) to erase it: " reply
	[[ $reply == "${DISK#/dev/}" ]] || die "Not confirmed, nothing was changed."
}

make_disk() {
	say "Partitioning $DISK"
	wipefs -aq "$DISK"
	sfdisk --quiet --wipe always --wipe-partitions always "$DISK" <<-EOF
		label: gpt
		size=${ESP_GIB}GiB,  type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="gentoo-esp"
		size=${SWAP_GIB}GiB, type=CA7D7CCB-63ED-4C53-861C-1742536059CC, name="gentoo-swap"
		                     type=CA7D7CCB-63ED-4C53-861C-1742536059CC, name="gentoo-root"
	EOF
	partprobe "$DISK" 2>/dev/null || true   # sfdisk normally does this itself
	udevadm settle
	partition_paths

	say "Encrypting"
	# Same passphrase for both: systemd remembers it, so boot asks only once.
	local part
	for part in "$SWAP_PART" "$ROOT_PART"; do
		printf '%s' "$LUKS_PASS" | cryptsetup luksFormat --batch-mode --type luks2 --key-file=- "$part"
	done
	open_luks

	say "Creating file systems"
	mkfs.vfat -F32 -n GENTOO_ESP "$ESP" >/dev/null
	mkswap -L gentoo-swap /dev/mapper/cryptswap >/dev/null
	mkfs.btrfs -qf -L gentoo /dev/mapper/cryptroot
	mkdir -p "$MNT"
	mount /dev/mapper/cryptroot "$MNT"
	local sv
	for sv in @ @home @snapshots; do btrfs -q subvolume create "$MNT/$sv"; done
	umount "$MNT"
}

open_luks() {
	local name part
	for name in cryptswap cryptroot; do
		[[ -e /dev/mapper/$name ]] && continue
		if [[ $name == cryptswap ]]; then part=$SWAP_PART; else part=$ROOT_PART; fi
		printf '%s' "$LUKS_PASS" | cryptsetup open --allow-discards --key-file=- "$part" "$name" \
			|| die "Could not unlock $part. Wrong passphrase?"
	done
}

BTRFS_OPTS=noatime,compress=zstd:1

mount_target() {
	say "Mounting the new system on $MNT"
	mkdir -p "$MNT"
	mountpoint -q "$MNT" || mount -o "$BTRFS_OPTS,subvol=@" /dev/mapper/cryptroot "$MNT"
	mkdir -p "$MNT"/{home,.snapshots,efi}
	mountpoint -q "$MNT/home"       || mount -o "$BTRFS_OPTS,subvol=@home" /dev/mapper/cryptroot "$MNT/home"
	mountpoint -q "$MNT/.snapshots" || mount -o "$BTRFS_OPTS,subvol=@snapshots" /dev/mapper/cryptroot "$MNT/.snapshots"
	mountpoint -q "$MNT/efi"        || mount -o umask=0077 "$ESP" "$MNT/efi"
	chmod 750 "$MNT/.snapshots"
	# Extra memory for large compiles.
	if ! grep -q "^$(readlink -f /dev/mapper/cryptswap) " /proc/swaps; then
		swapon /dev/mapper/cryptswap
	fi
}

verify_sig() { # verify_sig FILE [DETACHED_SIGNATURE]
	local keyring='' home out ok=1 fpr
	home=$(mktemp -d)
	local f
	for f in /usr/share/openpgp-keys/gentoo-release.asc /var/lib/gentoo/gkeys/keyrings/gentoo/release/pubring.gpg; do
		if [[ -r $f ]]; then keyring=$f; break; fi
	done
	if [[ -z $keyring ]]; then
		keyring=$home/keys.gpg
		curl -fsSL https://qa-reports.gentoo.org/output/service-keys.gpg -o "$keyring" \
			|| die "Could not download Gentoo's release keys."
	fi
	gpg --homedir "$home" --batch --quiet --import "$keyring" 2>/dev/null || true
	if [[ -n ${2:-} ]]; then
		out=$(gpg --homedir "$home" --batch --status-fd 1 --verify "$2" "$1" 2>/dev/null || true)
	else
		out=$(gpg --homedir "$home" --batch --status-fd 1 --verify "$1" 2>/dev/null || true)
	fi
	# The last field of VALIDSIG is the primary key fingerprint; it must be pinned.
	fpr=$(awk '$2=="VALIDSIG"{print $NF; exit}' <<<"$out")
	if [[ -n $fpr ]] && grep -qx "$fpr" <<<"$RELEASE_KEYS"; then ok=0; fi
	gpgconf --homedir "$home" --kill all 2>/dev/null || true
	rm -rf "$home"
	return "$ok"
}

install_stage3() {
	if [[ -e $MNT$STATE_DIR/stage3 ]]; then note "stage3 already unpacked"; return; fi
	say "Downloading the Gentoo base system (stage3)"
	local base=$MIRROR/releases/amd64/autobuilds dir=$MNT/.install variant path file
	mkdir -p "$dir"
	for variant in hardened-selinux-systemd hardened-systemd; do
		if curl -fsSL "$base/latest-stage3-amd64-$variant.txt" -o "$dir/latest.txt"; then break; fi
		variant=''
	done
	[[ -n $variant ]] || die "Could not find a systemd stage3 on the mirror."
	verify_sig "$dir/latest.txt" || die "Bad signature on the stage3 list."
	path=$(grep -oE '^[0-9TZ]+/stage3-[^ ]+\.tar\.xz' "$dir/latest.txt" | head -1)
	[[ -n $path ]] || die "Could not read the stage3 list."
	file=$dir/${path##*/}
	note "$path"
	curl -fL --progress-bar --retry 5 -C - "$base/$path" -o "$file"
	curl -fsSL "$base/$path.asc" -o "$file.asc"
	verify_sig "$file" "$file.asc" || die "Bad signature on the stage3 archive. Not using it."
	note "Signature OK, unpacking"
	tar xpf "$file" --xattrs-include='*.*' --numeric-owner -C "$MNT"
	rm -rf "$dir"
	install -d -m 700 "$MNT$STATE_DIR"
	touch "$MNT$STATE_DIR/stage3"
}

save_answers() {
	local v
	install -d -m 700 "$MNT$STATE_DIR"
	# No passwords in here.
	for v in KEYMAP XKB TIMEZONE LOCALE HOSTNAME_NEW USERNAME MIRROR; do
		printf '%s=%q\n' "$v" "${!v}"
	done > "$MNT$STATE_DIR/answers"
	{
		printf 'ESP_UUID=%q\n'       "$(blkid -s UUID -o value "$ESP")"
		printf 'LUKS_SWAP_UUID=%q\n' "$(cryptsetup luksUUID "$SWAP_PART")"
		printf 'LUKS_ROOT_UUID=%q\n' "$(cryptsetup luksUUID "$ROOT_PART")"
		printf 'ROOT_UUID=%q\n'      "$(blkid -s UUID -o value /dev/mapper/cryptroot)"
		printf 'SWAP_UUID=%q\n'      "$(blkid -s UUID -o value /dev/mapper/cryptswap)"
	} > "$MNT$STATE_DIR/disks"
}

enter_chroot() {
	say "Entering the new system"
	mountpoint -q /sys/firmware/efi/efivars \
		|| mount -t efivarfs efivarfs /sys/firmware/efi/efivars || true
	mountpoint -q "$MNT/proc" || mount -t proc proc "$MNT/proc"
	local d
	for d in sys dev; do
		mountpoint -q "$MNT/$d" || { mount --rbind "/$d" "$MNT/$d"; mount --make-rslave "$MNT/$d"; }
	done
	mountpoint -q "$MNT/run" || mount -t tmpfs -o mode=755 tmpfs "$MNT/run"
	# The stage3's resolv.conf may be a symlink into /run.
	rm -f "$MNT/etc/resolv.conf"
	cp -L /etc/resolv.conf "$MNT/etc/resolv.conf"
	install -m 700 "$SELF" "$MNT$STATE_DIR/install.sh"

	local rc=0
	printf '%s\n%s\n' "${ROOT_HASH:-}" "${USER_HASH:-}" | \
		chroot "$MNT" /usr/bin/env -i HOME=/root TERM="${TERM:-linux}" \
			PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
			/bin/bash "$STATE_DIR/install.sh" --in-chroot || rc=$?
	(( rc == 0 )) || die "Installation stopped (see above). Fix the cause, then run:  $0 --resume"
}

finish_live() {
	say "Unmounting"
	swapoff /dev/mapper/cryptswap || true
	sync
	umount -R "$MNT" || umount -Rl "$MNT"
	cryptsetup close cryptswap || true
	cryptsetup close cryptroot || true
	cat <<-EOF

	============================================================================
	 Gentoo is installed.

	 1. Reboot and remove the USB stick. Keep Secure Boot OFF for now.
	 2. Type your disk passphrase, then log in as "$USERNAME".
	    In sway: Super+Enter = terminal, Super+D = menu, Super+Shift+E = exit
	    Wi-Fi: run  nmtui
	 3. Turn on Secure Boot:   sudo gentoo-secureboot
	 4. After some days of normal use, turn on SELinux:   sudo gentoo-selinux
	============================================================================
	EOF
}

main_live() {
	SELF=$(readlink -f "$0")
	local resume=0
	case ${1:-} in
		'') ;;
		--resume) resume=1 ;;
		*) die "Usage: $0 [--resume]" ;;
	esac
	preflight
	choose_disk
	if (( resume )); then
		partition_paths
		cryptsetup isLuks "$ROOT_PART" || die "No unfinished installation found on $DISK."
		read -rsp "    Disk passphrase: " LUKS_PASS; echo
		open_luks
		mount_target
		install_stage3
		if [[ -e $MNT$STATE_DIR/answers ]]; then
			# shellcheck disable=SC1090
			. "$MNT$STATE_DIR/answers"
		else
			ask_questions
		fi
		save_answers
		if [[ ! -e $MNT$STATE_DIR/done.users ]]; then ask_passwords; fi
	else
		ask_questions
		say "Passwords"
		ask_secret LUKS_PASS "Disk passphrase (asked at every boot)"
		ask_passwords
		confirm_erase
		make_disk
		mount_target
		save_answers
		install_stage3
	fi
	enter_chroot
	finish_live
}

ask_passwords() {
	local pw
	ask_secret pw "Password for $USERNAME"
	USER_HASH=$(printf '%s' "$pw" | openssl passwd -6 -stdin)
	ask_secret pw "Password for root (administrator)"
	ROOT_HASH=$(printf '%s' "$pw" | openssl passwd -6 -stdin)
}

# =============================================================================
#  Part 2: runs inside the new system
# =============================================================================

step() { # step NAME FUNCTION : run once, remember success for --resume
	if [[ -e $STATE_DIR/done.$1 ]]; then note "already done: $1"; return; fi
	say "$1"
	"$2"
	touch "$STATE_DIR/done.$1"
}

# The live kernel has no SELinux policy, so Portage must not try to use it yet.
em() { FEATURES="-selinux -sesandbox" emerge --quiet-build=y --binpkg-respect-use=y "$@"; }

do_users() {
	local g groups=wheel
	for g in video audio input usb plugdev; do
		if getent group "$g" >/dev/null; then groups+=,$g; fi
	done
	id "$USERNAME" &>/dev/null || useradd -m -G "$groups" -s /bin/bash "$USERNAME"
	[[ -n $ROOT_HASH && -n $USER_HASH ]] || die "Missing passwords."
	printf 'root:%s\n%s:%s\n' "$ROOT_HASH" "$USERNAME" "$USER_HASH" | chpasswd -e
}

do_system_config() {
	cat > /etc/fstab <<-EOF
		UUID=$ROOT_UUID  /            btrfs  noatime,compress=zstd:1,subvol=@           0 0
		UUID=$ROOT_UUID  /home        btrfs  noatime,compress=zstd:1,subvol=@home       0 0
		UUID=$ROOT_UUID  /.snapshots  btrfs  noatime,compress=zstd:1,subvol=@snapshots  0 0
		UUID=$ESP_UUID   /efi         vfat   umask=0077,noatime                         0 2
		UUID=$SWAP_UUID  none         swap   sw                                         0 0
	EOF
	if [[ ! -f /usr/share/zoneinfo/$TIMEZONE ]]; then
		warn "Unknown timezone $TIMEZONE, using UTC. Change it later with timedatectl."
		TIMEZONE=UTC
	fi
	ln -sfn "../usr/share/zoneinfo/$TIMEZONE" /etc/localtime
	printf 'en_US.UTF-8 UTF-8\n%s UTF-8\n' "$LOCALE" | sort -u > /etc/locale.gen
	locale-gen
	echo "LANG=$LOCALE"         > /etc/locale.conf
	echo "KEYMAP=$KEYMAP"       > /etc/vconsole.conf
	echo "$HOSTNAME_NEW"        > /etc/hostname
	systemd-machine-id-setup

	# --- kernel command line. It is sealed inside the signed kernel image. ---
	# Gentoo's kernel leaves SELinux out of its default LSM list, so it has to
	# be named here or SELinux silently stays off.
	mkdir -p /etc/kernel/install.conf.d /etc/dracut.conf.d
	echo "root=UUID=$ROOT_UUID rootfstype=btrfs rootflags=subvol=@ rw" \
		"rd.luks.name=$LUKS_ROOT_UUID=cryptroot rd.luks.name=$LUKS_SWAP_UUID=cryptswap" \
		"rd.luks.options=discard resume=UUID=$SWAP_UUID" \
		"selinux=1 lsm=lockdown,landlock,yama,selinux,bpf quiet" > /etc/kernel/cmdline
	echo gentoo > /etc/kernel/entry-token
	echo 'BOOT_ROOT=/efi' > /etc/kernel/install.conf.d/10-installer.conf
	cat > /etc/kernel/uki.conf <<-'EOF'
		[UKI]
		SecureBootSigningTool=sbsign
		SecureBootPrivateKey=/var/lib/sbctl/keys/db/db.key
		SecureBootCertificate=/var/lib/sbctl/keys/db/db.pem
	EOF
	cat > /etc/dracut.conf.d/10-installer.conf <<-'EOF'
		hostonly="yes"
		hostonly_mode="sloppy"
		hostonly_cmdline="no"
		add_dracutmodules+=" crypt btrfs resume "
	EOF
}

do_portage_config() {
	local cores mem jobs
	cores=$(nproc); mem=$(awk '/MemTotal/{print int($2/1048576)+1}' /proc/meminfo)
	# About 2 GB of memory per compile job.
	jobs=$(( mem / 2 < cores ? mem / 2 : cores )); (( jobs >= 1 )) || jobs=1

	cat > /etc/portage/make.conf <<-EOF
		COMMON_FLAGS="-O2 -pipe"
		CFLAGS="\${COMMON_FLAGS}"
		CXXFLAGS="\${COMMON_FLAGS}"
		FCFLAGS="\${COMMON_FLAGS}"
		FFLAGS="\${COMMON_FLAGS}"
		LC_MESSAGES=C.UTF-8

		MAKEOPTS="-j$jobs -l$cores"
		GENTOO_MIRRORS="$MIRROR"

		# Use Gentoo's signed prebuilt packages whenever they fit.
		FEATURES="getbinpkg binpkg-request-signature"

		ACCEPT_LICENSE="-* @FREE @BINARY-REDISTRIBUTABLE"
		USE="dbus policykit wayland X alsa pipewire pulseaudio screencast dist-kernel"
		POLICY_TYPES="mcs"
	EOF
	# The SELinux stage3 ships without this file, and without it everything
	# would be compiled from source.
	mkdir -p /etc/portage/binrepos.conf
	cat > /etc/portage/binrepos.conf/gentoo.conf <<-EOF
		[gentoo]
		priority = 1
		sync-uri = $MIRROR/releases/amd64/binpackages/23.0/x86-64
		location = /var/cache/binhost/gentoo
		verify-signature = true
	EOF
	local d
	for d in package.use package.accept_keywords package.mask; do mkdir -p "/etc/portage/$d"; done
	cat > /etc/portage/package.use/10-installer <<-'EOF'
		*/* SELINUX_POLICY_TYPES: -* mcs
		sys-apps/systemd boot cryptsetup kernel-install tpm ukify
		sys-kernel/installkernel dracut systemd systemd-boot uki ukify
		media-video/pipewire sound-server pipewire-alsa
		media-libs/freetype harfbuzz
		gui-wm/sway wallpapers
		gui-apps/swaybg gdk-pixbuf
	EOF
}

do_sync()    { emerge-webrsync; }
do_profile() { eselect profile set "$PROFILE"; getuto; }

do_selinux_base() {
	# The policy store must exist before anything else pulls in a policy module.
	mkdir -p /etc/selinux
	printf 'SELINUX=permissive\nSELINUXTYPE=mcs\n' > /etc/selinux/config
	em --oneshot --noreplace sec-policy/selinux-base
	# selinux-base may bring its own copy; make sure ours is the one in use.
	rm -f /etc/selinux/._cfg*_config
	printf 'SELINUX=permissive\nSELINUXTYPE=mcs\n' > /etc/selinux/config
	em --oneshot --noreplace sec-policy/selinux-base-policy
}

do_signing_keys() {
	em --noreplace app-crypt/sbctl app-crypt/sbsigntools
	[[ -e /var/lib/sbctl/keys/db/db.key ]] || sbctl create-keys
	# Only now: without keys, Portage would invent a throwaway one and use that.
	cat >> /etc/portage/make.conf <<-'EOF'

		# Secure Boot: sign boot loader and kernel with the keys made by sbctl.
		SECUREBOOT_SIGN_KEY="/var/lib/sbctl/keys/db/db.key"
		SECUREBOOT_SIGN_CERT="/var/lib/sbctl/keys/db/db.pem"
	EOF
	echo 'sys-apps/systemd secureboot' > /etc/portage/package.use/20-secureboot
}

do_world() { em --update --deep --newuse @world; }

do_bootloader() {
	em --noreplace sys-kernel/installkernel sys-kernel/dracut sys-boot/efibootmgr \
		sys-fs/cryptsetup sys-fs/btrfs-progs sys-fs/dosfstools
	[[ -e /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed ]] || die "The boot loader was not signed."
	bootctl --esp-path=/efi --variables=yes install \
		|| bootctl --esp-path=/efi --variables=no install
	mkdir -p /efi/loader
	printf 'timeout 3\nconsole-mode keep\neditor yes\n' > /efi/loader/loader.conf
}

do_kernel() {
	em --noreplace sys-kernel/linux-firmware sys-firmware/intel-microcode sys-firmware/sof-firmware
	em --noreplace sys-kernel/gentoo-kernel-bin
	# The kernel may have been pulled in before the firmware and microcode above.
	# Build the signed image once more so that it contains them.
	emerge --config sys-kernel/gentoo-kernel-bin
	local uki found=0
	for uki in /efi/EFI/Linux/*.efi; do
		[[ -e $uki ]] || continue
		sbverify --cert /var/lib/sbctl/keys/db/db.pem "$uki" >/dev/null \
			|| die "$uki is not signed correctly."
		found=1; note "signed: $uki"
	done
	(( found )) || die "No kernel image was installed in /efi/EFI/Linux."
}

do_desktop() {
	em --noreplace \
		gui-wm/sway gui-apps/swaylock gui-apps/swayidle gui-apps/swaybg \
		gui-apps/wmenu gui-apps/mako gui-apps/grim gui-apps/slurp gui-apps/wl-clipboard \
		gui-terms/foot x11-base/xwayland gui-libs/xdg-desktop-portal-wlr \
		media-video/pipewire media-video/wireplumber \
		media-fonts/dejavu media-fonts/noto \
		gui-libs/greetd gui-apps/tuigreet \
		sys-auth/polkit app-admin/sudo net-misc/networkmanager sys-power/power-profiles-daemon

	install -d -m 750 /etc/sudoers.d
	echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
	chmod 440 /etc/sudoers.d/wheel
	visudo -cq

	cat > /etc/greetd/config.toml <<-'EOF'
		[terminal]
		vt = 7

		[default_session]
		command = "tuigreet --time --remember --cmd sway"
		user = "greetd"
	EOF
	# "sleep" means: suspend, then hibernate after an hour if nobody comes back.
	# With a kernel that cannot hibernate, systemd falls back to plain suspend.
	mkdir -p /etc/systemd/logind.conf.d /etc/systemd/sleep.conf.d
	printf '[Login]\nSleepOperation=suspend-then-hibernate suspend\nHandleLidSwitch=sleep\nHandleLidSwitchExternalPower=sleep\n' \
		> /etc/systemd/logind.conf.d/10-installer.conf
	printf '[Sleep]\nHibernateDelaySec=60min\n' > /etc/systemd/sleep.conf.d/10-installer.conf

	local home; home=$(getent passwd "$USERNAME" | cut -d: -f6)
	if [[ ! -e $home/.config/sway/config ]]; then
		install -d -o "$USERNAME" -g "$USERNAME" "$home/.config" "$home/.config/sway"
		cp /etc/sway/config "$home/.config/sway/config"
		cat >> "$home/.config/sway/config" <<-EOF

			### Added by the installer
			input type:keyboard xkb_layout "$XKB"
			input type:touchpad tap enabled
			exec mako
			# Lock after 5 minutes, screen off after 6, sleep after 15 when on battery
			exec swayidle -w timeout 300 'swaylock -f -c 222222' timeout 360 'swaymsg "output * power off"' resume 'swaymsg "output * power on"' timeout 900 'systemd-ac-power || systemctl sleep' before-sleep 'swaylock -f -c 222222'
			bindsym Mod4+Escape exec swaylock -f -c 222222
		EOF
		chown "$USERNAME:$USERNAME" "$home/.config/sway/config"
	fi
}

do_services() {
	systemctl preset-all --preset-mode=enable-only
	# NetworkManager handles the network; waiting for networkd would stall boot.
	systemctl disable systemd-networkd.service systemd-networkd.socket \
		systemd-networkd-wait-online.service 2>/dev/null || true
	systemctl enable NetworkManager.service systemd-resolved.service \
		systemd-timesyncd.service systemd-boot-update.service fstrim.timer greetd.service \
		power-profiles-daemon.service
	systemctl set-default graphical.target
	systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service
}

do_helpers() {
	cat > /usr/local/sbin/gentoo-secureboot <<-'EOF'
		#!/bin/bash
		# Puts your Secure Boot keys into the firmware.
		set -euo pipefail
		[[ $EUID == 0 ]] || { echo "Run with sudo."; exit 1; }
		echo "Checking that everything on the boot partition is signed:"
		bad=0
		for f in /efi/EFI/systemd/systemd-bootx64.efi /efi/EFI/BOOT/BOOTX64.EFI /efi/EFI/Linux/*.efi; do
			if sbverify --cert /var/lib/sbctl/keys/db/db.pem "$f" >/dev/null 2>&1
			then echo "  ok       $f"; else echo "  UNSIGNED $f"; bad=1; fi
		done
		[[ $bad == 0 ]] || { echo "Stopping: enabling Secure Boot now would stop the PC from booting."; exit 1; }
		var() { od -An -t u1 -j4 -N1 "/sys/firmware/efi/efivars/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2>/dev/null | tr -d ' '; }
		if [[ $(var SecureBoot) == 1 ]]; then echo "Secure Boot is already on."; exit 0; fi
		if [[ $(var SetupMode) != 1 ]]; then
			cat <<-'TXT'

			Your firmware is not in "Setup Mode" yet:
			  1. Run:  systemctl reboot --firmware-setup
			  2. In the Secure Boot menu choose "Reset to Setup Mode", "Clear keys"
			     or "Delete all keys". Leave Secure Boot off. Save and boot Gentoo.
			  3. Run this command again.
			TXT
			exit 1
		fi
		# Microsoft's keys stay included: some graphics cards need them to start.
		sbctl enroll-keys --microsoft
		echo
		echo "Done. Now run:  systemctl reboot --firmware-setup"
		echo "and turn Secure Boot on. Check afterwards with:  bootctl status"
	EOF
	cat > /usr/local/sbin/gentoo-selinux <<-'EOF'
		#!/bin/bash
		# Moves SELinux from "only log" (permissive) to "block" (enforcing).
		set -euo pipefail
		[[ $EUID == 0 ]] || { echo "Run with sudo."; exit 1; }
		usage() {
			cat <<-'TXT'
			gentoo-selinux status   what would have been blocked since boot
			gentoo-selinux relabel  repair file labels (then reboot)
			gentoo-selinux try      block for real, only until the next reboot
			gentoo-selinux on       block for real, permanently
			gentoo-selinux off      back to only logging
			TXT
		}
		set_mode() { sed -i "s/^SELINUX=.*/SELINUX=$1/" /etc/selinux/config; }
		case ${1:-} in
			status)
				echo "Mode now: $(getenforce)"
				echo "Denials since boot (count, program, wanted type):"
				journalctl -b -o cat --no-pager | grep -E 'avc: +denied' \
					| sed -nE 's/.*comm="([^"]*)".*tcontext=([^ ]*).*/\1  \2/p' \
					| sort | uniq -c | sort -rn | head -30 || true ;;
			relabel) rlpkg -a -r; echo "Done. Please reboot." ;;
			try)
			     # sway's graphics code and browsers generate code in memory;
			     # without this switch sway cannot start in enforcing mode.
			     setsebool -P allow_execmem on
			     setenforce 1; echo "Enforcing until reboot. If something breaks, just reboot." ;;
			on)  [[ $(getenforce) == Enforcing ]] || { echo "Run 'gentoo-selinux try' first and use the PC for a while."; exit 1; }
			     set_mode enforcing; echo "Enforcing is now permanent." ;;
			off) set_mode permissive; setenforce 0 || true; echo "Only logging again." ;;
			*) usage ;;
		esac
	EOF
	chmod 755 /usr/local/sbin/gentoo-secureboot /usr/local/sbin/gentoo-selinux
}

do_labels() {
	# setfiles works without a running SELinux kernel. Bind mounts reach the
	# files hidden below /dev, /proc and friends.
	local fc=/etc/selinux/mcs/contexts/files/file_contexts view=/run/relabel
	[[ -s $fc ]] || die "SELinux policy is missing ($fc)."
	rm -f /etc/selinux/._cfg*_config      # packaged default, ours stays
	mkdir -p "$view"
	mount --bind / "$view"
	mount --bind /home "$view/home"
	mount --bind /.snapshots "$view/.snapshots"
	# setfiles does not cross into other mounts by itself, so name them.
	setfiles -F -r "$view" "$fc" "$view"
	setfiles -F -r "$view" "$fc" "$view/home"
	setfiles -F -r "$view" "$fc" "$view/.snapshots"
	umount -R "$view"
	rmdir "$view"
}

main_chroot() {
	IN_CHROOT=1
	read -r ROOT_HASH || true
	read -r USER_HASH || true
	exec </dev/null            # nothing below may wait for input
	# shellcheck disable=SC1091
	. /etc/profile
	# shellcheck disable=SC1091
	. "$STATE_DIR/answers"
	# shellcheck disable=SC1091
	. "$STATE_DIR/disks"
	step users          do_users
	step system-config  do_system_config
	step portage-config do_portage_config
	step package-list   do_sync
	step profile        do_profile
	step selinux-policy do_selinux_base
	step signing-keys   do_signing_keys
	step base-system    do_world
	step boot-loader    do_bootloader
	step kernel         do_kernel
	step desktop        do_desktop
	step services       do_services
	step helpers        do_helpers
	ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
	step selinux-labels do_labels
}

case ${1:-} in
	--in-chroot) main_chroot ;;
	*)           main_live "$@" ;;
esac
