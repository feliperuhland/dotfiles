# dotfiles

Sway-based desktop configuration managed with Ansible and Jinja2 templates.

## Setup

```sh
git clone <repo> ~/dotfiles
cd ~/dotfiles
cp local_config.yaml.example local_config.yaml
# edit local_config.yaml with your machine settings
./dotfiles install
dotfiles
```

## Usage

```sh
dotfiles          # sync and apply all configs
dotfiles install  # (re)install the dotfiles command to ~/.local/bin
dotfiles system   # root-level config: lid/sleep, hibernation, firewall, SELinux (sudo)
```

## Power management

`config.power` in `local_config.yaml` drives both sides:

- sway (`dotfiles`): swayidle powers screens off, locks `lock_delay`
  seconds later and optionally sleeps after per-state idle times; `scripts/power-state` reports the
  state (`docked`, `ac` or `battery`, docked meaning logind's `Docked`).
  Every sleep locks first via `before-sleep`. `scripts/keep-awake`
  (system mode `a`, or click `awake` in waybar) skips all of that and
  makes logind ignore the lid until toggled off.

## Claude Code in waybar

Claude Code runs in docker containers that bind-mount the host's
`~/.claude`. `dotfiles` copies `scripts/claude-hook` and
`scripts/claude-statusline` into `~/.claude/waybar/` (POSIX sh only, no jq,
so they run in any container) and merges a `statusLine` and session hooks
into `~/.claude/settings.json`, keeping other keys and your own hooks. Each
session keeps a state file (working, or waiting for you) with its container
hostname and why it waits (new, done, failed, a question, or permission and
the tool's name), and the status line a usage file with only the 5-hour and weekly
percentages and reset times (nothing else from its input is written); the
host merges them, newest window and highest percentage winning. Waybar's
`claude` module (`scripts/claude-usage`, host side, needs jq and docker
access) counts containers with a session (the one that changed last), highlights how many
wait for you, and shows the usage, which only updates while a session runs.

## Quickshell (opt in)

`quickshell/` is a [Quickshell](https://quickshell.org) 0.3.2 config that
replaces waybar, mako, fuzzel and swaylock in one process. `dotfiles`
always symlinks it to `~/.config/quickshell/` (with a generated
`Settings.qml` holding the colors, outputs and thresholds); sway only runs
it with `shell: quickshell` in `local_config.yaml` (default `waybar`).

- **Quiet bar**: kernel, workspaces, sway mode, tray and clock. Everything else
  appears only when it needs you: claude waiting, battery under 15% and
  not charging, temperature at `temp_critical`, disk at 90%, offline, keep
  awake on, muted. A dot counts unread notifications.
- **Feed**: the middle of the bar shows the notifications you haven't
  dismissed, newest first, a new one every 8 s. Click acts, right click
  dismisses, the wheel goes through them; it holds still under the mouse.
  `$mod+Shift+n` acts on the one shown on the output you're on.
- **Palette** (`$mod+d`): claude sessions, windows, apps and actions in one
  list, with the numbers the bar leaves out under the input. Prefixes
  `c ` claude, `w ` windows, `>` actions, `=` calculator (Enter copies).
  Arrows or ctrl+j/k, Enter, Esc. A claude session (here or its
  notification) focuses the first window whose title names its container,
  or opens the claude panel on it when there is none.
- **Stats** (`$mod+i`, `info` in the palette, or click the kernel version): a
  dropdown with one line per number (cpu, ram, disk, temperature, ...). j/k or
  a click opens a line to show more (`scripts/stats-detail`): top programs,
  drives, sensors, pending updates. gg/G jump, Enter or l acts on the line,
  q or Esc closes. On vol, + - m change the output and Enter opens the mixer:
  j/k pick an output, input or program, h/l volume, m mute, Enter makes a
  device the default, Esc goes back. The mouse works too.
- **Calendar** (click the clock, or `calendar` in the palette): a month with
  ISO week numbers. h j k l move by day, across months; H/L month, J/K year,
  t today, q or Esc closes.
- **Claude**: usage with reset times and every session, with why it waits and
  for how long. Click "claude N waiting" on the bar or a claude line in the
  stats dropdown, or run `claude details` in the palette. Click a session (or
  j/k, Enter) to focus its window.
- **Overview** (`$mod+tab`): every workspace as window boxes, with a frame
  of each output behind the workspace it shows (sway can't capture single
  windows). h/l window, j/k workspace, 1-9 go, shift+1-9 send the window,
  Enter focus, `/` filter, Esc. A box with an amber edge holds a claude
  session that waits for you.
- **Notifications**: with the sender's picture or app icon, else its first
  letter. Toasts top right (critical ones stay), history on
  `$mod+n` or a click on the bar's dot (j/k, Enter or click act, d or right
  click dismiss, D clear all). A claude session that
  starts waiting posts one.
- **Lock** (`scripts/qs-lock`, used by swayidle and system mode `l`):
  clock, date, password (PAM, swaylock's `/etc/pam.d/swaylock` stack) and
  counts only. `qs-lock` returns once sway confirms the lock and falls
  back to swaylock if Quickshell isn't running or doesn't confirm in 5 s.

If Quickshell crashes while locked, sway keeps the screen locked and blank
(that is the protocol doing its job). Switch to a tty (ctrl+alt+F2), log in
and run `swaymsg -s /run/user/$(id -u)/sway-ipc.*.sock exec quickshell`,
then go back (ctrl+alt+F1) and unlock. To go back to waybar, remove
`shell: quickshell` and run `dotfiles`. Either way, log out and in after
switching: a reload alone leaves mako (or Quickshell) holding the
notification service, so the other one can't take it.

## Firewall

`dotfiles system` installs `templates/nftables.conf.j2` as
`/etc/nftables.conf` (checked with `nft -c` first) and enables
`nftables.service`. Everything is dropped by default; inbound allows SSH,
ICMP and DHCP replies, outbound allows DNS, NTP, SSH, HTTP(S), DHCP, ICMP
and all of 192.168.0.0/16. `firewall.proton_vpn: true` in
`local_config.yaml` also allows Proton VPN (4446, 4454, 5228, TCP and UDP).
The ruleset replaces only its own `inet filter` table, so Docker's tables
survive a reload.

## Sandbox

There's no `~/Downloads`, `~/Documents` and so on: `dotfiles` creates
`~/Sandbox`, points every XDG user dir at it (`~/.config/user-dirs.dirs`)
and sets `enabled=False` in `~/.config/user-dirs.conf` so
`xdg-user-dirs-update` doesn't recreate the defaults. Existing ones are
left alone. Each app confined by SELinux gets its own config paths plus
`~/Sandbox/<app>` and nothing else in `$HOME`.

## SELinux

With `selinux: true` in `local_config.yaml`, `dotfiles system` compiles
every `<name>.te` (and optional `<name>.fc`) in `selinux/` with the devel
`Makefile` and loads it as module `dotfiles_<name>` (checked with
`semodule` first), then relabels the app paths under `$HOME` it can touch.
A module's permissive-ness (a `permissive <type>;` line in its `.te`) is
compiled in, so unlike the AppArmor profiles this repo used on Arch there's
no separate complain-mode flag to drift from the kernel's view. A module
deleted from `selinux/`, or all of them once `selinux: false` (the
default), is unloaded and removed the same way; modules from packages are
left alone. Start new modules with a `permissive <type>;` line until the
logs are clean (`ausearch`/`audit2allow`, see the comment in `lumo.te`).

Modules so far (each also needs its `~/Sandbox/<app>` in `sync.yaml`):

- `lumo`: Lumo by Proton, ported from this repo's Arch/AppArmor profile but
  not a byte-for-byte translation (SELinux has no path-based `ix`/`Ux` or
  dbus-message mediation) and ships permissive until tuned on this
  machine. Its own config/data/cache plus `~/Sandbox/lumo`. Set Lumo's
  allowed folders to `~/Sandbox/lumo`.

The kernel side is up to you: boot with `selinux=1 security=selinux`, on
Gentoo's `selinux` profile, with the filesystem already relabeled
(`touch /.autorelabel` and reboot once, after installing `sec-policy/*`).
Without it, modules are installed but not enforced, and the run warns.

## Structure

```
templates/      Jinja2 templates for each config file
generated/      Rendered configs (gitignored, symlinked to $HOME)
scripts/        Utility scripts symlinked to ~/.local/bin
quickshell/     Quickshell config symlinked to ~/.config/quickshell
selinux/        SELinux policy modules loaded with semodule
local_config.yaml  Machine-specific variables (gitignored)
sync.yaml       Ansible playbook (user configs)
system.yaml     Ansible playbook (root-level power and firewall config)
dotfiles        Entry point script
```

## Dependencies

- ansible
- sway, waybar, mako, fuzzel, foot
- neovim
- swaylock, swayidle
- upower (critical battery action), e2fsprogs (filefrag)
- kanshi
- nftables
- dracut (initramfs, for the hibernate resume hook)
- sys-fs/btrfs-progs 5.0+, only if the swap file is on Btrfs (needs
  `btrfs inspect-internal map-swapfile` for resume_offset)
- sys-kernel/selinux-sources or a `selinux` kernel USE flag, `sys-apps/policycoreutils`,
  `sys-apps/checkpolicy`, `sec-policy/selinux-base-policy` (the `selinux/`
  policy modules; only with `selinux: true`)
- brightnessctl, playerctl, pactl
- grim, slurp
- libnotify (notify-send)
- curl, jq
- app-portage/portage-utils (`qatom`, for the waybar/quickshell updates count)
- quickshell 0.3.2, only with `shell: quickshell`; available from the GURU
  overlay. Uses upower, pipewire, NetworkManager (nmcli) and swaymsg
