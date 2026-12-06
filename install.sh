#!/usr/bin/env bash
# Usage: ./install.sh [machine]
#   machine: name of a file in machines/ (without .lua) to install as ~/.config/hypr/local.lua
#            (and machines/<machine>.mise.toml, if any, as ~/.config/mise/conf.d/machine.toml,
#            machines/<machine>.greeter.lua, if any, as /etc/greetd/local.lua, and
#            machines/<machine>.wireplumber.conf, if any, as ~/.config/wireplumber/wireplumber.conf.d/50-machine.conf,
#            machines/<machine>.hwdb, if any, as /etc/udev/hwdb.d/90-machine.hwdb,
#            machines/<machine>.display-modes, if any, as ~/.config/hypr/display-modes, and
#            machines/<machine>.healthcheck-ignore, if any, as ~/.config/healthcheck/ignore)
#
# On a fresh Arch install, straight from GitHub (add `-s -- <machine>` after bash for a machine):
#   curl -fsSL https://raw.githubusercontent.com/latnikovs/dotfiles-arch/main/install.sh | bash
set -euo pipefail

# Piped into bash there is no script file: install git, clone the repo to ~/dotfiles
# (or update it) and run its copy of this script. That copy reads from the terminal,
# not from the pipe, so the sudo password comes from the keyboard.
if [[ ! -f ${BASH_SOURCE[0]:-} ]]; then
  sudo pacman -S --needed --noconfirm git
  if [[ -d $HOME/dotfiles/.git ]]; then
    git -C "$HOME/dotfiles" pull --ff-only
  else
    git clone https://github.com/latnikovs/dotfiles-arch.git "$HOME/dotfiles"
  fi
  exec "$HOME/dotfiles/install.sh" "$@" </dev/tty
fi

cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

machine=${1:-}
if [[ -n $machine && ! -f machines/$machine.lua ]]; then
  echo "No such machine: machines/$machine.lua" >&2
  exit 1
fi

# ── Output ───────────────────────────────────────────────────────────────────
# The terminal gets a short list of steps. Everything else, each command (traced)
# and all it prints, goes to a log in ~/.local/state/dotfiles; install.log there is
# the latest. A failed step shows the end of the log.
log_dir=$HOME/.local/state/dotfiles
log=$log_dir/install-$(date +%Y%m%d-%H%M%S).log
mkdir -p "$log_dir"
(umask 077 && : >"$log")
ln -sfn "${log##*/}" "$log_dir/install.log"
# The ten newest are kept (the names sort by date)
logs=("$log_dir"/install-*.log)
if ((${#logs[@]} > 10)); then
  rm -f "${logs[@]:0:${#logs[@]}-10}"
fi

# On a terminal, a spinner and colours; otherwise (piped, redirected) one plain line
# per finished step. Icons: Nerd Font symbols in terminals that bundle them, plain
# Unicode in others, ASCII on the Linux console, whose fonts have neither.
# DOTFILES_ICONS=nerd|unicode|ascii overrides the guess, NO_COLOR turns colours off.
ui=plain clear_line='' c_reset='' c_bold='' c_dim='' c_red='' c_green='' c_yellow='' c_blue='' c_cyan=''
if [[ -t 1 ]]; then
  ui=fancy
  clear_line=$'\r\e[K'
  if [[ -z ${NO_COLOR:-} ]]; then
    c_reset=$'\e[0m' c_bold=$'\e[1m' c_dim=$'\e[90m' c_red=$'\e[31m' c_green=$'\e[32m'
    c_yellow=$'\e[33m' c_blue=$'\e[34m' c_cyan=$'\e[36m'
  fi
fi
icons=${DOTFILES_ICONS:-}
if [[ -z $icons ]]; then
  case ${TERM:-} in
  linux) icons=ascii ;;
  xterm-kitty | xterm-ghostty) icons=nerd ;;
  *) icons=unicode ;;
  esac
fi
declare -A glyph
case $icons in
nerd)
  # check, xmark, warning, info-circle, file-text, lock, flag-checkered, archlinux,
  # angle-right; then the sections: package, link, apps, cogs, desktop, monitor, wifi
  glyph=([ok]=$'\uf00c' [fail]=$'\uf00d' [warn]=$'\uf071' [note]=$'\uf05a' [log]=$'\uf15c'
    [lock]=$'\uf023' [done]=$'\uf11e' [title]=$'\uf303' [section]=$'\uf105' [sep]=·
    [packages]=$'\U000f03d7' [dotfiles]=$'\uf0c1' [apps]=$'\U000f003b' [services]=$'\uf085'
    [desktop]=$'\uf108' [machine]=$'\U000f0379' [network]=$'\U000f05a9')
  spinner=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  ;;
unicode)
  glyph=([ok]=✓ [fail]=✗ [warn]=! [note]=› [log]=› [lock]=› [title]=◆ [section]=▸ [sep]=·)
  spinner=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  ;;
*)
  glyph=([ok]=+ [fail]=x [warn]=! [note]=- [log]=- [lock]=- [title]='*' [section]='>' [sep]=-)
  spinner=('|' / - "\\")
  ;;
esac

now() { printf -v "$1" '%(%s)T' -1; }
# duration <var> <seconds>: 42s, 3m07s
duration() {
  if (($2 >= 60)); then
    printf -v "$1" '%dm%02ds' $(($2 / 60)) $(($2 % 60))
  else
    printf -v "$1" '%ds' "$2"
  fi
}

# While a step works: its title, how long it has taken and the log's latest line
spin() {
  trap - EXIT
  local title=$1 start=$2 cols i=0 t took line room
  cols=$(stty size </dev/tty 2>/dev/null) && cols=${cols#* } || cols=0
  ((cols > 0)) || cols=80
  while kill -0 $$ 2>/dev/null; do
    now t
    duration took $((t - start))
    line=$(tail -n 1 "$log" 2>/dev/null) || line=''
    line=${line##*$'\r'}
    line=${line//[^[:print:]]/}
    # A traced command: "+ <line number>: command"
    [[ $line =~ ^\++\ [0-9]+:\ (.*) ]] && line=${BASH_REMATCH[1]}
    room=$((cols - 12 - ${#title} - ${#took}))
    ((room > 8)) && line="  ${line:0:room}" || line=''
    printf '%s   %s %s %s%s%s' "$clear_line" "$c_cyan${spinner[i++ % ${#spinner[@]}]}$c_reset" \
      "$title" "$c_dim$took" "$line" "$c_reset" >&3
    sleep 0.15
  done
}
spin_pid=''
spin_stop() {
  [[ -n $spin_pid ]] || return 0
  kill "$spin_pid" 2>/dev/null || true
  wait "$spin_pid" 2>/dev/null || true
  spin_pid=''
}

step_title='' step_start=0 step_notes=() warnings=()
# mark <icon>: the running step's final line, with the time it took and its notes
mark() {
  local t took=''
  now t
  ((t - step_start < 1)) || duration took $((t - step_start))
  printf '%s   %s %-34s %s\n' "$clear_line" "$1" "$step_title" "$c_dim$took$c_reset" >&3
  ((${#step_notes[@]} == 0)) || printf '%s\n' "${step_notes[@]}" >&3
  step_notes=()
}
step_end() {
  [[ -n $step_title ]] || return 0
  spin_stop
  mark "$c_green${glyph[ok]}$c_reset"
  step_title=''
}
# step <title>: ends the running step, as done, and starts this one
step() {
  { set +x; } 2>/dev/null
  step_end
  step_title=$1
  now step_start
  printf '\n==> %s\n' "$1"
  if [[ $ui == fancy ]]; then
    spin "$1" "$step_start" &
    spin_pid=$!
  fi
  set -x
}
# section <icon> <title>
section() {
  { set +x; } 2>/dev/null
  step_end
  printf '\n %s %s\n' "$c_blue${glyph[$1]:-${glyph[section]}}$c_reset" "$c_bold$2$c_reset" >&3
  printf '\n### %s\n' "$2"
  set -x
}
# Shown under the running step once it ends; warnings again in the summary
warn() {
  { set +x; } 2>/dev/null
  warnings+=("$1")
  printf 'warning: %s\n' "$1"
  step_notes+=("     $c_yellow${glyph[warn]} $1$c_reset")
  set -x
}
note() {
  { set +x; } 2>/dev/null
  printf 'note: %s\n' "$1"
  step_notes+=("     $c_blue${glyph[note]}$c_reset $1")
  set -x
}

run_start=0
now run_start
log_shown=${log/#"$HOME"/\~}
finish() {
  { set +x; } 2>/dev/null
  step_end
  local t took w count=''
  now t
  duration took $((t - run_start))
  case ${#warnings[@]} in
  0) ;;
  1) count=", ${c_yellow}1 warning$c_reset" ;;
  *) count=", $c_yellow${#warnings[@]} warnings$c_reset" ;;
  esac
  printf '\n %s %s in %s%s\n' "$c_green${glyph[done]:-${glyph[ok]}}$c_reset" "${c_bold}Done$c_reset" "$took" "$count" >&3
  for w in "${warnings[@]}"; do
    printf '   %s\n' "$c_yellow${glyph[warn]} $w$c_reset" >&3
  done
  printf '   %s\n' "$c_dim${glyph[log]} Log: $log_shown$c_reset" \
    "$c_dim${glyph[note]} After the first run, reboot for the login screen$c_reset" >&3
}
# On a failure (set -e) or Ctrl+C: the step that failed and the end of the log
on_exit() {
  { set +x; } 2>/dev/null
  local status=$1
  spin_stop
  [[ -z ${sudo_keepalive:-} ]] || kill "$sudo_keepalive" 2>/dev/null || true
  if ((status != 0)); then
    [[ -z $step_title ]] || mark "$c_red${glyph[fail]}$c_reset"
    if ((status == 130)); then
      printf '\n %s\n' "$c_red${c_bold}Interrupted$c_reset" >&3
    else
      printf '\n %s %s\n' "$c_red${c_bold}Failed$c_reset" "${c_dim}(exit $status); the step's log ends with:$c_reset" >&3
      # From the failed step's own part of the log, the last 15 lines
      awk '/^==> /{n=0; next} !/: on_exit [0-9]+$/{line[++n]=$0}
                END{for (i = n > 15 ? n - 14 : 1; i <= n; i++) print line[i]}' "$log" |
        sed "s/^/     $c_dim/; s/\$/$c_reset/" >&3
    fi
    printf '\n   %s\n   %s\n' "${glyph[log]} Full log: $log_shown" \
      "${glyph[note]} Fix the problem and run ./install.sh${machine:+ $machine} again; it picks up where it can" >&3
  fi
  [[ $ui != fancy ]] || printf '\e[?25h' >&3
}

printf '\n %s %s\n   %s\n' "$c_blue${glyph[title]}$c_reset" "${c_bold}Dotfiles$c_reset${machine:+ $c_dim${glyph[sep]}$c_reset $machine}" \
  "$c_dim${glyph[log]} Log: $log_shown$c_reset"
# The password, once: kept fresh in the background so no later sudo asks for it
# behind the spinner
sudo -v -p "   ${glyph[lock]} sudo password for %u: "

exec 3>&1
exec >>"$log" 2>&1 </dev/null
trap 'on_exit $?' EXIT
[[ $ui != fancy ]] || printf '\e[?25l' >&3
while kill -0 $$ 2>/dev/null; do
  sudo -n -v
  sleep 60
done &
sudo_keepalive=$!
printf '%s: ./install.sh %s on %s (%s), dotfiles at %s\n' "$(date '+%F %T')" "$machine" "$(uname -n)" \
  "$(uname -m)" "$(git rev-parse --short HEAD 2>/dev/null || echo '?')"
PS4='+ ${LINENO}: '
set -x

# ── Install ──────────────────────────────────────────────────────────────────
section packages Packages
# Arch Linux ARM (the VM): its default mirrorlist is a single GeoIP redirector, which can
# send every request to a mirror behind on sync, and pacman then has nothing to fall back
# to. Direct mirrors first, the redirector last. (x86_64 gets reflector further down.)
if [[ $(uname -m) == aarch64 ]]; then
  step 'Mirrors (Arch Linux ARM)'
  sudo install -Dm644 /dev/stdin /etc/pacman.d/mirrorlist <<'CONF'
# Written by dotfiles/install.sh
Server = http://de.mirror.archlinuxarm.org/$arch/$repo
Server = http://de4.mirror.archlinuxarm.org/$arch/$repo
Server = http://dk.mirror.archlinuxarm.org/$arch/$repo
Server = http://hu.mirror.archlinuxarm.org/$arch/$repo
Server = http://mirror.archlinuxarm.org/$arch/$repo
CONF
fi
step 'System packages'
# -Syu: sync first, or a package the mirror updated since the last sync 404s; the upgrade
# comes with it, as Arch does not support partial upgrades (-Sy alone)
sudo pacman -Syu --needed --noconfirm - < <(grep -vE '^\s*(#|$)' packages.txt)

# Hardware-specific packages, only on machines that have the hardware.
# AMD CPU: microcode updates, loaded early by mkinitcpio's microcode hook.
if grep -q '^vendor_id.*AuthenticAMD' /proc/cpuinfo; then
  step 'AMD microcode'
  sudo pacman -S --needed --noconfirm amd-ucode
fi
# AMD GPU, integrated or a card (PCI vendor 0x1002): Mesa's OpenGL and video
# decoding, and its Vulkan driver
if grep -qx 0x1002 /sys/class/drm/card*/device/vendor 2>/dev/null; then
  step 'AMD graphics drivers'
  sudo pacman -S --needed --noconfirm mesa vulkan-radeon
fi

section dotfiles Dotfiles
step 'Linking configs (stow)'
for pkg in */; do
  pkg=${pkg%/}
  [[ $pkg == machines || $pkg == keepassxc || $pkg == browser-policies || $pkg == greeter || $pkg == console || $pkg == syncthing || $pkg == limine || $pkg == archinstall || $pkg == plymouth ]] && continue
  stow --no-folding --restow -t "$HOME" "$pkg"
done

# Wallpapers whose licenses keep them out of the repo, by URL (hypr/.config/hypr/wallpapers.remote)
step 'Wallpapers (download)'
"$HOME/.config/hypr/scripts/wallpaper" fetch || warn "Some wallpapers couldn't be downloaded; rerun ~/.config/hypr/scripts/wallpaper fetch"

# zsh as the login shell (zsh/.zprofile starts Hyprland); through sudo, so chsh
# doesn't ask for the password
step 'Login shell: zsh'
if [[ $(getent passwd "$USER" | cut -d: -f7) != /usr/bin/zsh ]]; then
  sudo chsh -s /usr/bin/zsh "$USER"
fi

step 'tmux plugins'
# tmux plugins: tpm itself, then the plugins tmux.conf lists
if [[ ! -d $HOME/.tmux/plugins/tpm ]]; then
  git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
fi
"$HOME/.tmux/plugins/tpm/bin/install_plugins"
# tmux-fingers is a Crystal program. Its plugin offers a prebuilt binary only for
# x86_64 and the AUR package is x86_64-only, so it is built here from the plugin's
# own checkout, on any arch. Rebuilt when the checkout's version moves past the binary's.
fingers=$HOME/.tmux/plugins/tmux-fingers
if [[ -d $fingers ]]; then
  want=$(sed -n 's/^version: *//p' "$fingers/shard.yml")
  have=$("$fingers/bin/tmux-fingers" version 2>/dev/null || true)
  if [[ $have != "$want" ]]; then
    (cd "$fingers" && WIZARD_INSTALLATION_METHOD=build-from-source shards build --production)
  fi
fi

step 'mise and dev tools'
# mise: dev tools from ~/.config/mise/config.toml (Node, pnpm, Go, Java, …). Arch Linux
# ARM has no mise package, so there it comes from mise's own installer.
export PATH="$HOME/.local/bin:$PATH"
if ! command -v mise >/dev/null; then
  if pacman -Si mise &>/dev/null; then
    sudo pacman -S --needed --noconfirm mise
  else
    curl -fsSL https://mise.run | sh
  fi
fi
if [[ -n $machine && -f machines/$machine.mise.toml ]]; then
  mkdir -p "$HOME/.config/mise/conf.d"
  cp "machines/$machine.mise.toml" "$HOME/.config/mise/conf.d/machine.toml"
fi
# Audio rules the machine needs (read when WirePlumber starts)
if [[ -n $machine && -f machines/$machine.wireplumber.conf ]]; then
  mkdir -p "$HOME/.config/wireplumber/wireplumber.conf.d"
  cp "machines/$machine.wireplumber.conf" "$HOME/.config/wireplumber/wireplumber.conf.d/50-machine.conf"
fi
mise install

section apps Apps
# yay, for what only the AUR has; built by hand the first time
if ! command -v yay >/dev/null; then
  step 'yay (AUR helper)'
  yay_build=$(mktemp -d)
  git clone https://aur.archlinux.org/yay-bin.git "$yay_build"
  # Built, then installed by us: makepkg -i installs through `sudo -k` (pacman 7.1),
  # which ignores the kept-fresh password and asks again, unseen behind the spinner
  (cd "$yay_build" && makepkg --noconfirm)
  mapfile -t yay_pkgs < <(cd "$yay_build" && makepkg --packagelist | grep -v -- '-debug-[^/]*$')
  sudo pacman -U --needed --noconfirm "${yay_pkgs[@]}"
  rm -rf "$yay_build"
fi
step 'Brave Origin, Chrome, cliamp, Disktree, gtypist, OpenSCAD (AUR)'
# Brave Origin: Brave without Rewards, Wallet, VPN and the AI assistant
yay -S --needed --noconfirm brave-origin-bin
# Google Chrome, for Claude in Chrome (its extension comes from the policies below);
# Google's own build for both x86_64 and aarch64
yay -S --needed --noconfirm google-chrome
# cliamp: Winamp-style terminal music player (SUPER + SHIFT + M)
yay -S --needed --noconfirm cliamp-bin
# Its yt-dlp (a dependency) reads the browser's YouTube cookies (cookies_from in
# cliamp's config.toml); Chrome and Brave keep their key in gnome-keyring, which
# yt-dlp reaches only through python-secretstorage
sudo pacman -S --needed --noconfirm python-secretstorage
# YouTube Music from the Chrome sign-in. cliamp owns config.toml (it saves the theme
# there), so only this table is seeded. The keyring is named: under Hyprland yt-dlp
# can't tell which one the desktop uses, falls back to plain text and decrypts nothing,
# and `cliamp setup` writes plain "chrome"
cliamp_conf=$HOME/.config/cliamp/config.toml
mkdir -p "${cliamp_conf%/*}"
if ! grep -qsx '\[ytmusic\]' "$cliamp_conf"; then
  printf '\n[ytmusic]\nenabled = true\ncookies_from = "chrome+gnomekeyring"\n' >>"$cliamp_conf"
else
  sed -i 's/^cookies_from = "\(chrome\|brave\)"$/cookies_from = "\1+gnomekeyring"/' "$cliamp_conf"
fi
# Disktree: treemap of what fills a disk, to mark and trash it (glib2's gio trash)
yay -S --needed --noconfirm disktree-bin
# gtypist: GNU Typist, touch-typing lessons in the terminal. Its tarball is signed and
# the keyservers yay asks return the key without user IDs, so import the copy the AUR
# package ships (the PKGBUILD pins the fingerprint)
gtypist_key=02AEC665007301C280C5C43A0FB807D2E7C7C96C
if ! gpg --list-keys "$gtypist_key" &>/dev/null; then
  curl -fsSL "https://aur.archlinux.org/cgit/aur.git/plain/keys/pgp/$gtypist_key.asc?h=gtypist" | gpg --import
fi
yay -S --needed --noconfirm gtypist
# OpenSCAD: 3D CAD from scripts (.scad), for 3D printing. Built from master: extra's
# openscad is the 2021.01 release, without the Manifold renderer (much faster on big
# models). `updates run` doesn't pass --devel, so it stays at the commit it was built
# from; `yay -S openscad-git` rebuilds it
yay -S --needed --noconfirm openscad-git
# MediaTek MT7927 Wi-Fi 7 card (PCI 14c3:7927): its Bluetooth firmware isn't in
# linux-firmware (only the Wi-Fi blobs are), so the AUR package extracts it from the
# ASUS Windows driver. Drop it once linux-firmware-mediatek ships
# mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin, or pacman stops on a file conflict.
if grep -qsx 'PCI_ID=14C3:7927' /sys/bus/pci/devices/*/uevent; then
  step 'MT7927 Bluetooth firmware (AUR)'
  yay -S --needed --noconfirm mt7927-bt-firmware
fi

step 'Claude Code'
# Claude Code: Anthropic's native installer, which keeps it updated itself
command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash
# Its status line (claude/.claude/statusline.sh). settings.json also holds what
# each machine sets for itself (plugins, permissions), so only its own keys are set.
claude_settings=$HOME/.claude/settings.json
[[ -s $claude_settings ]] || echo '{}' >"$claude_settings"
jq '.statusLine = {"type": "command", "command": "~/.claude/statusline.sh"}' "$claude_settings" >"$claude_settings.new"
mv "$claude_settings.new" "$claude_settings"
# Keep the Read tool out of secrets files (CLAUDE.md says so too; this doesn't stop cat
# through Bash). Added to the machine's own deny rules, not replacing them.
jq '.permissions.deny = ((.permissions.deny // []) + ["Read(**/.envrc)", "Read(**/.env)", "Read(**/.env.*)"] | unique)' \
  "$claude_settings" >"$claude_settings.new"
mv "$claude_settings.new" "$claude_settings"
# The hooks that publish each Claude's state to the tmux bar and the Prefix + a picker
# (tmux/.tmux/scripts/claude-state.sh). Only their own entries are replaced, so other
# hooks on an event stay.
jq '
    def state($event; $state):
        .hooks[$event] = ((.hooks[$event] // [])
            | map(select(any(.hooks[]?; .command | test("claude-state\\.sh")) | not)))
            + [{"hooks": [{"type": "command", "command": "~/.tmux/scripts/claude-state.sh \($state)", "timeout": 5}]}];
    state("SessionStart"; "idle") | state("UserPromptSubmit"; "busy")
    | state("PreToolUse"; "busy") | state("PostToolUse"; "busy")
    | state("Notification"; "notify") | state("Stop"; "idle") | state("SessionEnd"; "clear")
' "$claude_settings" >"$claude_settings.new"
mv "$claude_settings.new" "$claude_settings"
# herdr, the agent workspace manager the tmux workspaces replaced: its Claude hook
# (~/.claude/hooks/herdr-agent-state.sh and its settings.json entry), the package, and its
# config and sessions
if pacman -Q herdr-bin &>/dev/null; then
  herdr integration uninstall claude || true
  sudo pacman -Rns --noconfirm herdr-bin
  rm -rf "$HOME/.config/herdr"
fi

section services Services
step 'Audio (PipeWire)'
# Audio: WirePlumber and the PulseAudio socket, in the user session
systemctl --user enable --now wireplumber.service pipewire-pulse.socket

step 'Bluetooth'
# Bluetooth daemon; the bar hides its icon on machines without an adapter
sudo systemctl enable --now bluetooth.service

step 'Printing (CUPS)'
# Printing: CUPS, started when something prints. Network printers are found over mDNS by
# Avahi, and modern ones print without drivers (IPP Everywhere, AirPrint); Print Settings
# in the app launcher adds the rest. No cups-browsed: print dialogs list
# network printers through CUPS without it, and it was the way in for remote attacks
# (CVE-2024-47176).
# Avahi only looks: it doesn't announce this machine or its services on the network
sudo sed -i -E 's/^#?disable-publishing=.*/disable-publishing=yes/' /etc/avahi/avahi-daemon.conf
# systemd-resolved gives mDNS up to Avahi (two on one port miss replies), and nss-mdns
# resolves .local names (printer.local) through Avahi instead
if systemctl list-unit-files systemd-resolved.service &>/dev/null; then
  sudo install -Dm644 /dev/stdin /etc/systemd/resolved.conf.d/10-mdns-avahi.conf <<'INI'
[Resolve]
MulticastDNS=no
INI
  sudo systemctl try-restart systemd-resolved.service
fi
if ! grep -q '^hosts:.*mdns' /etc/nsswitch.conf; then
  sudo sed -i -E '/^hosts:/s/\<(resolve|dns)\>/mdns_minimal [NOTFOUND=return] &/' /etc/nsswitch.conf
fi
sudo systemctl enable --now avahi-daemon.service cups.socket
sudo systemctl try-restart avahi-daemon.service

step 'Tailscale'
# Tailscale daemon, with the user as its operator so the bar can connect, disconnect
# and pick exit nodes without sudo (the setting waits until tailscaled is listening)
sudo systemctl enable --now tailscaled.service
for _ in {1..10}; do
  sudo tailscale set --operator="$USER" 2>/dev/null && break
  sleep 1
done

step 'Syncthing'
# Syncthing: ~/notes and ~/Documents, with paired devices over Tailscale only
# (syncthing/setup; pairing is by hand, see the README)
systemctl --user enable --now syncthing.service
syncthing_id=$(syncthing/setup | sed -n 's/^Syncthing device ID: //p')
note "Device ID: $syncthing_id"

step 'User services at boot (linger)'
# Lingering: the user's systemd manager starts at boot and outlives the last logout, so
# the enabled user services (Syncthing, rootless Docker) run without a login. A logout,
# a crashed Hyprland or a broken login screen then leaves sync and containers running,
# and a disk unlocked without anyone typing (Tang, later) still comes back with them.
sudo loginctl enable-linger "$USER"

step 'Clock (chrony)'
# chrony instead of systemd-timesyncd: timesyncd corrects a big offset only when it
# starts and after that only slews, so a clock that jumps behind (a paused VM, a
# long suspend, a reset hardware clock) stays wrong for hours. makestep 1 -1 steps
# it whenever it is off by over a second; rtcsync keeps the hardware clock in line.
sudo install -Dm644 /dev/stdin /etc/chrony.conf <<'CONF'
pool 2.arch.pool.ntp.org iburst
driftfile /var/lib/chrony/drift
makestep 1 -1
rtcsync
CONF
sudo systemctl disable --now systemd-timesyncd.service
sudo systemctl enable chronyd.service
sudo systemctl restart chronyd.service

step 'Swap on zram'
# Swap: zram, compressed in RAM, half its size. The sysctls are the usual ones for
# swap this fast: swap before dropping file cache, one page at a time.
sudo install -Dm644 /dev/stdin /etc/systemd/zram-generator.conf <<'INI'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
INI
sudo install -Dm644 /dev/stdin /etc/sysctl.d/99-zram.conf <<'INI'
vm.swappiness = 180
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.page-cluster = 0
INI
sudo sysctl -q --load /etc/sysctl.d/99-zram.conf
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service

step 'Out-of-memory killer (earlyoom)'
# When both RAM and swap are under 10% free, earlyoom stops the process using the most
# memory, before the kernel thrashes for minutes and the desktop freezes. systemd-oomd
# can't do this here: it kills whole cgroups, and every app Hyprland starts shares the
# session's. Prefer: browser tabs and mail, which reload. Avoid: the desktop itself, and
# terminals and tmux, which hold work and agents. -n notifies (systembus-notify, started
# by hyprland.lua); -r 0 turns off the hourly memory report. No quotes or spaces in the
# regexes: systemd splits the arguments at whitespace.
sudo install -Dm644 /dev/stdin /etc/default/earlyoom <<'CONF'
EARLYOOM_ARGS="-r 0 -n --prefer (^|/)(brave|chrome|chromium|thunderbird)$ --avoid (^|/)(init|systemd.*|sshd|greetd|Hyprland|Xwayland|quickshell|hypridle|hyprlock|pipewire.*|wireplumber|kitty|tmux.*|keepassxc)$"
CONF
sudo systemctl enable earlyoom.service
sudo systemctl restart earlyoom.service

step 'Disk health (smartd)'
# smartd checks every disk's SMART status every 30 minutes and runs a short self-test
# daily at noon (when the machine is likely on); problems go to the journal, where
# scripts/healthcheck reports them. -n standby leaves sleeping hard disks asleep. Its
# unit skips itself in a virtual machine, which has no SMART disks.
sudo install -Dm644 /dev/stdin /etc/smartd.conf <<'CONF'
DEVICESCAN -a -n standby,q -s S/../.././12
CONF
sudo systemctl enable smartd.service
sudo systemctl restart smartd.service

step 'Docker, rootless'
# Docker, rootless: the daemon is a user service, so containers can do no more than
# you can. (The docker group would hand out root without a password.) Published
# ports are ordinary user processes, which the firewall below covers like any other.
# .zprofile points DOCKER_HOST (and Testcontainers) at the user daemon's socket.
yay -S --needed --noconfirm docker-rootless-extras
# User namespace ids for the containers (useradd normally adds these)
if ! grep -q "^$USER:" /etc/subuid; then
  sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 "$USER"
fi
# Lets containers take CPU, memory and I/O limits (docker run --memory …)
sudo install -Dm644 /dev/stdin /etc/systemd/system/user@.service.d/delegate.conf <<'INI'
[Service]
Delegate=cpu cpuset io memory pids
INI
sudo systemctl daemon-reload
# The system-wide daemon and the docker group, from before rootless
sudo systemctl disable --now docker.service docker.socket
if getent group docker | cut -d: -f4 | tr , '\n' | grep -qx "$USER"; then
  sudo gpasswd -d "$USER" docker
fi
systemctl --user enable --now docker.socket

step 'Firewall (ufw)'
# Firewall: nothing comes in except over Tailscale (the tailnet is trusted, so the
# Mac can reach this machine), everything goes out
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0
# mDNS replies from the local network, so Avahi can find printers: multicast only
sudo ufw allow in proto udp to 224.0.0.251 port 5353 comment mDNS
sudo ufw allow in proto udp to ff02::fb port 5353 comment mDNS
sudo ufw --force enable
sudo systemctl enable ufw.service
sudo ufw reload

step 'Public network hygiene'
# No LLMNR: a mistyped name would be asked of the whole local network, and on public
# Wi-Fi anyone can answer (Responder-style spoofing). Tailscale's MagicDNS and mDNS
# cover the names that matter.
if systemctl list-unit-files systemd-resolved.service &>/dev/null; then
  sudo install -Dm644 /dev/stdin /etc/systemd/resolved.conf.d/20-no-llmnr.conf <<'INI'
[Resolve]
LLMNR=no
INI
  sudo systemctl try-restart systemd-resolved.service
fi
# Wi-Fi gets a MAC address of its own per network (the same one each time on that
# network, so home DHCP reservations keep working after the first connect) and keeps
# the hostname out of DHCP, so hotspots can't follow the machine or learn its name.
# Wired connections keep the real MAC and hostname.
sudo install -Dm644 /dev/stdin /etc/NetworkManager/conf.d/20-wifi-privacy.conf <<'INI'
[connection-wifi-privacy]
match-device=type:wifi
wifi.cloned-mac-address=stable
ipv4.dhcp-send-hostname=false
ipv6.dhcp-send-hostname=false
INI
if systemctl is-active --quiet NetworkManager.service; then
  sudo nmcli general reload conf
fi

step 'SSH server'
# SSH server, reachable only over Tailscale (the firewall above): keys only, no
# root. The Mac's key goes in ~/.ssh/authorized_keys by hand.
sudo install -Dm644 /dev/stdin /etc/ssh/sshd_config.d/10-hardening.conf <<'CONF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
CONF
sudo sshd -t
sudo systemctl enable --now sshd.service

step 'Strongbox SFTP (passwords folder only)'
# Strongbox on the iPhone opens ~/Documents/passwords over SFTP as its own chrooted
# user, which sees only that folder (strongbox/setup; its key goes in by hand)
strongbox/setup

step 'Backups (restic)'
# Optional: a daily, encrypted backup of the KeePass database to Google Cloud Storage.
# Setting it up asks questions, so install.sh doesn't: run restic/setup once. Here it
# only reinstalls the units on a machine that already has it set up.
backups=$(restic/setup --units)
[[ -z $backups ]] || note "$backups"

step 'Maintenance timers'
# Weekly upkeep: paccache keeps the last three versions of each package, fstrim
# tells the SSD which blocks are free, fwupd refreshes the firmware list (updates
# themselves stay manual: fwupdmgr update)
sudo systemctl enable --now paccache.timer fstrim.timer fwupd-refresh.timer
# Colour in pacman's output
sudo sed -i 's/^#Color$/Color/' /etc/pacman.conf
# Mirrors: reflector picks the fastest recently synced HTTPS mirrors near Latvia, weekly.
# x86_64 only: Arch Linux ARM (the VM) has its own mirrors, which reflector doesn't know.
if [[ $(uname -m) == x86_64 ]]; then
  sudo pacman -S --needed --noconfirm reflector
  sudo install -Dm644 /dev/stdin /etc/xdg/reflector/reflector.conf <<'CONF'
--save /etc/pacman.d/mirrorlist
--protocol https
--country LV,LT,EE,FI,SE,PL,DE
--latest 10
--sort rate
CONF
  sudo systemctl enable reflector.timer
  sudo systemctl start reflector.service
fi
# kernel-modules-hook: a kernel update keeps the running kernel's modules,
# and this removes them at the next boot. Arch Linux ARM kernels (the VM) don't install
# vmlinuz where its pacman hook looks, so there it does nothing.
sudo systemctl enable linux-modules-cleanup.service

# Snapshots: with / on Btrfs, snapper snapshots it before and after
# every pacman transaction (snap-pac), so an update that breaks the system can be
# undone. /home isn't snapshotted: rolling it back would lose your work.
step 'Snapshots (snapper)'
if [[ $(findmnt -no FSTYPE /) != btrfs ]]; then
  note "/ is $(findmnt -no FSTYPE /), not Btrfs: no snapshots"
else
  sudo pacman -S --needed --noconfirm snapper btrfs-progs
  if ! sudo snapper --no-dbus --csvout list-configs --columns config | grep -qx root; then
    # archinstall makes /.snapshots a subvolume of its own (@.snapshots), but
    # create-config insists on creating it: let it, then mount archinstall's back
    if mountpoint -q /.snapshots; then
      sudo umount /.snapshots
      sudo rmdir /.snapshots
      sudo snapper --no-dbus -c root create-config /
      sudo btrfs subvolume delete /.snapshots
      sudo mkdir /.snapshots
      sudo mount /.snapshots
    else
      sudo snapper --no-dbus -c root create-config /
    fi
    sudo chmod 750 /.snapshots
  fi
  # The last ten, at any age (five updates, before and after); no hourly snapshots
  sudo snapper --no-dbus -c root set-config NUMBER_LIMIT=10 NUMBER_LIMIT_IMPORTANT=10 \
    NUMBER_MIN_AGE=0 TIMELINE_CREATE=no
  sudo systemctl disable --now snapper-timeline.timer
  sudo systemctl enable --now snapper-cleanup.timer
  # Quotas (snapper's space-aware cleanup) slow Btrfs down a lot; the limits above are by count
  sudo btrfs quota disable /
  sudo pacman -S --needed --noconfirm snap-pac

  # With Limine as the bootloader, each snapshot also gets a boot menu entry
  # (limine-snapper-sync, with its kernel kept on the boot partition), so a system an
  # update broke still boots as it was before. Booted, a snapshot is read-only with
  # a throwaway writable layer on top, and a notification offers to restore it.
  # limine-mkinitcpio-hook writes the kernel entries from /etc/default/limine.
  if pacman -Q limine &>/dev/null && [[ -d /sys/firmware/efi ]]; then
    step 'Snapshot boot menu (Limine)'
    esp=''
    for dir in /boot /efi /boot/efi; do
      [[ $(findmnt -no FSTYPE "$dir" 2>/dev/null) == vfat ]] && {
        esp=$dir
        break
      }
    done
    [[ -n $esp ]] || {
      echo "No boot partition (vfat) at /boot, /efi or /boot/efi" >&2
      exit 1
    }
    # archinstall's own config, where it put it, holds the kernel command line
    archinstall_conf=$(sudo find "$esp" -maxdepth 3 -name limine.conf ! -path "$esp/limine.conf" -print -quit)
    rebuild=no
    if [[ ! -f /etc/default/limine ]]; then
      cmdline=$(sudo sed -nE 's/^\s*(kernel_)?cmdline:\s*//p; T; q' "${archinstall_conf:-$esp/limine.conf}")
      [[ -n $cmdline ]] || {
        echo "No kernel command line in archinstall's limine.conf" >&2
        exit 1
      }
      sudo install -Dm644 /dev/stdin /etc/default/limine <<CONF
# Limine boot entries (limine-mkinitcpio-hook) and snapshot entries (limine-snapper-sync),
# written by install.sh; limine-update applies changes
ESP_PATH="$esp"
TARGET_OS_NAME="Arch Linux"
KERNEL_CMDLINE[default]="$cmdline"
BOOT_ORDER="*, *fallback, Snapshots"
# Limine also as the firmware's fallback loader, in case an update drops its boot entry
ENABLE_LIMINE_FALLBACK=yes
FIND_BOOTLOADERS=yes
SNAPPER_CONFIG_NAME="root"
# Entries only for the snapshots taken before each update (the "after" ones are the
# system as it is) and without the fallback kernels, which saves boot partition space
EXCLUDE_SNAPSHOT_TYPES="post"
EXCLUDE_SNAPSHOT_ENTRIES="*fallback, Windows*, windows*"
SNAPSHOT_FORMAT_CHOICE=0
CONF
      rebuild=yes
    fi
    # Our limine.conf (Nord colours); the entries are generated into it. The old one is
    # kept beside it as limine.conf.archinstall.
    if ! sudo grep -q '^/+' "$esp/limine.conf" 2>/dev/null; then
      ! sudo test -f "$esp/limine.conf" || sudo cp "$esp/limine.conf" "$esp/limine.conf.archinstall"
      sudo install -Dm644 limine/limine.conf "$esp/limine.conf"
      rebuild=yes
    fi
    # Built from source with GraalVM, a large download, the first time
    yay -S --needed --noconfirm limine-mkinitcpio-hook limine-snapper-sync
    # The initramfs hook that puts a writable layer over a booted read-only snapshot,
    # after filesystems in the HOOKS that count (the last file that sets them);
    # systemd-based initramfs images need the sd- one
    hooks_conf=$(grep -l '^HOOKS=' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/*.conf 2>/dev/null | tail -n 1 || true)
    if ! grep -qE '^HOOKS=.*btrfs-overlayfs' "$hooks_conf"; then
      overlay_hook=btrfs-overlayfs
      grep -qE '^HOOKS=.*\<systemd\>' "$hooks_conf" && overlay_hook=sd-btrfs-overlayfs
      sudo sed -i -E "/^HOOKS=/s/\<filesystems\>/& $overlay_hook/" "$hooks_conf"
      rebuild=yes
    fi
    [[ $rebuild == no ]] || sudo limine-update
    if ! sudo grep -q '^/+' "$esp/limine.conf"; then
      ! sudo test -f "$esp/limine.conf.archinstall" || sudo cp "$esp/limine.conf.archinstall" "$esp/limine.conf"
      echo "limine-update wrote no boot entries; archinstall's limine.conf is back" >&2
      exit 1
    fi
    # archinstall's copy next to its Limine binary would win over ours; that binary's
    # boot entry then finds ours at the top of the boot partition
    if [[ -n $archinstall_conf ]]; then
      sudo mv "$archinstall_conf" "$archinstall_conf.archinstall"
    fi
    sudo systemctl enable --now limine-snapper-sync.service
    sudo limine-snapper-sync
  fi
fi

section desktop Desktop
step 'Boot splash (Plymouth)'
# Plymouth: a Nord splash (plymouth/nord) from early boot until the login screen, with
# the disk password field in it: the encrypt hook asks through Plymouth when it runs,
# and falls back to its text prompt when it doesn't. Its hook goes right after udev
# (systemd, in a systemd-based initramfs), before encrypt. The initramfs is rebuilt
# with the kernel command line below.
initramfs_stale=no
if pacman -Si plymouth &>/dev/null; then
  sudo pacman -S --needed --noconfirm plymouth
  theme_dir=/usr/share/plymouth/themes/nord
  if ! diff -rq plymouth/nord "$theme_dir" &>/dev/null; then
    sudo rm -rf "$theme_dir"
    sudo install -Dm644 -t "$theme_dir" plymouth/nord/*
    initramfs_stale=yes
  fi
  if [[ $(plymouth-set-default-theme) != nord ]]; then
    sudo plymouth-set-default-theme nord
    initramfs_stale=yes
  fi
  hooks_conf=$(grep -l '^HOOKS=' /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d/*.conf 2>/dev/null | tail -n 1 || true)
  if [[ -n $hooks_conf ]] && ! grep -qE '^HOOKS=.*\<plymouth\>' "$hooks_conf"; then
    plymouth_after=udev
    grep -qE '^HOOKS=.*\<systemd\>' "$hooks_conf" && plymouth_after=systemd
    sudo sed -i -E "/^HOOKS=/s/\<$plymouth_after\>/& plymouth/" "$hooks_conf"
    initramfs_stale=yes
  fi
fi

step 'Quiet boot'
# No kernel or systemd messages on screen during boot: the splash until the disk
# password field or the login screen. systemd's status lines still show when a unit
# fails or startup stalls, and the journal keeps everything. The console's Nord colours
# (console/vtrgb) go on the command line too, so the text console has them from the
# first line, the disk password prompt included when Plymouth isn't there. Options
# already on the kernel command line, with any value, stay as they are. From the next boot.
mapfile -t vtrgb <console/vtrgb
quiet_opts=(quiet splash loglevel=3 systemd.show_status=auto rd.udev.log_level=3 vt.global_cursor_default=0
  "vt.default_red=${vtrgb[0]}" "vt.default_grn=${vtrgb[1]}" "vt.default_blu=${vtrgb[2]}")
# add_quiet_opts <file> <regex for the command line's lines>: appends the missing
# options to those lines (inside the closing quote, if there is one)
add_quiet_opts() {
  local opt key
  for opt in "${quiet_opts[@]}"; do
    key=${opt%%=*}
    sudo sed -i -E "/$2/{/[[:space:]\"]${key//./\\.}(=|[[:space:]\"]|\$)/!s/(\"?)[[:space:]]*\$/ $opt\1/}" "$1"
  done
}
esp=''
for dir in /boot /efi /boot/efi; do
  [[ $(findmnt -no FSTYPE "$dir" 2>/dev/null) == vfat ]] && {
    esp=$dir
    break
  }
done
if [[ -f /etc/default/limine ]]; then
  # Limine with limine-mkinitcpio-hook (Snapshots above): the entries come from here
  limine_before=$(cat /etc/default/limine)
  add_quiet_opts /etc/default/limine '^KERNEL_CMDLINE\[default\]='
  # limine-update rebuilds the initramfs too
  if [[ $(cat /etc/default/limine) != "$limine_before" || $initramfs_stale == yes ]]; then
    sudo limine-update
    initramfs_stale=no
  fi
elif [[ -n $esp ]] && sudo test -d "$esp/loader/entries"; then
  # systemd-boot
  while IFS= read -r entry; do
    add_quiet_opts "$entry" '^options[[:space:]]'
  done < <(sudo find "$esp/loader/entries" -maxdepth 1 -name '*.conf')
elif [[ -n $esp ]] && pacman -Q limine &>/dev/null; then
  # Limine with its entries written by hand (archinstall's)
  while IFS= read -r conf; do
    add_quiet_opts "$conf" '^[[:space:]]*(kernel_)?cmdline:'
  done < <(sudo find "$esp" -maxdepth 3 -name limine.conf)
else
  warn "Unknown bootloader: add ${quiet_opts[*]} to the kernel command line by hand"
fi
[[ $initramfs_stale == no ]] || sudo mkinitcpio -P

step 'Login screen (greetd)'
# Login: greetd on tty1. With the root filesystem on LUKS, the disk password at boot
# already proved who is there, so the first session of each boot starts without a
# login. After a logout, and on unencrypted machines, the login
# screen (greeter/) asks: a Hyprland of its own running a Quickshell greeter, with
# tuigreet on the console if that fails. The session runs through a zsh login
# shell, so Hyprland gets .zprofile (mise shims, the SSH agent) just as it does
# when started from a tty login.
sudo install -Dm755 /dev/stdin /usr/local/bin/hyprland-session <<'SH'
#!/bin/sh
# Hyprland's early log (stdout, until it has read its config) to a file, not the console
exec zsh -lc 'state=${XDG_STATE_HOME:-$HOME/.local/state}; mkdir -p "$state"; exec start-hyprland >"$state/hyprland-session.log" 2>&1'
SH
sudo install -Dm755 greeter/dotfiles-greeter /usr/local/bin/dotfiles-greeter
sudo install -Dm644 greeter/hyprland.lua /etc/greetd/hyprland.lua
sudo install -Dm644 greeter/shell.qml /etc/greetd/quickshell/shell.qml
sudo install -Dm644 hypr/.config/hypr/wallpapers/nord-0-black-moon.jpg /etc/greetd/wallpaper.jpg
# The greeter user's home is /, so it gets one to write caches to
sudo install -d -o greeter -g greeter -m700 /var/lib/dotfiles-greeter
{
  cat <<TOML
[terminal]
vt = 1

[default_session]
command = "env DOTFILES_GREETER_USER=$USER /usr/local/bin/dotfiles-greeter"
user = "greeter"
TOML
  if lsblk -s -no TYPE "$(findmnt -no SOURCE -v /)" | grep -qx crypt; then
    cat <<TOML

[initial_session]
command = "/usr/local/bin/hyprland-session"
user = "$USER"
TOML
  fi
} | sudo install -Dm644 /dev/stdin /etc/greetd/config.toml
# From the next boot; starting it now would stop the tty1 session this may run in
sudo systemctl enable greetd.service

step 'Console colours and font'
# The console (ttys, and tuigreet if the login screen fails): Nord colours, loaded
# at boot by setvtrgb (console/vtrgb holds Nord's 16 terminal colours, with the
# background as colour 0), and Terminus sized for the screen. The font applies from
# the next boot, and to the disk password prompt once mkinitcpio next runs.
sudo install -Dm644 console/vtrgb /etc/vtrgb
sudo install -Dm644 /dev/stdin /etc/systemd/system/console-nord.service <<'INI'
[Unit]
Description=Nord colours for the Linux console
DefaultDependencies=no
After=systemd-vconsole-setup.service
Before=sysinit.target

[Service]
Type=oneshot
ExecStart=/usr/bin/setvtrgb /etc/vtrgb

[Install]
WantedBy=sysinit.target
INI
sudo systemctl daemon-reload
sudo systemctl enable --now console-nord.service
fb_height=$(cut -d, -f2 /sys/class/graphics/fb0/virtual_size 2>/dev/null || echo 0)
if ((fb_height >= 2000)); then
  console_font=ter-v32b
elif ((fb_height >= 1400)); then
  console_font=ter-v24b
else
  console_font=ter-v20b
fi
sudo touch /etc/vconsole.conf
sudo sed -i '/^FONT=/d' /etc/vconsole.conf
echo "FONT=$console_font" | sudo tee -a /etc/vconsole.conf >/dev/null

step 'Keyring and SSH agent'
# Keyring: the default one, where apps keep their secrets (Brave's storage key, the
# git and gh tokens), has no password: the auto-login has none to unlock
# it with, so it would ask every boot. It sits on the LUKS disk, and an unlocked keyring
# is open to every app of the user anyway. Made only before any app has made one; an
# existing keyring gets an empty password through its change-password dialog.
keyrings=$HOME/.local/share/keyrings
if [[ ! -e $keyrings/default && ! -e $keyrings/Default_Keyring.keyring ]]; then
  install -d -m700 "$keyrings"
  (umask 077 && cat >"$keyrings/Default_Keyring.keyring" <<KEYRING
[keyring]
display-name=Default Keyring
ctime=$(date +%s)
mtime=0
lock-on-idle=false
lock-after=false
KEYRING
  )
  echo Default_Keyring >"$keyrings/default"
fi
# PAM only starts the daemon. Its auth and password hooks would make a "login"
# keyring locked with the login password, and the auto-login, which has no password,
# then prompts for it every boot. PAM keeps one stack per type, so appending lands
# the line last in its stack; optional means a keyring failure never blocks a login.
# Older installs had the auth and password lines: they are removed.
pam_add() {
  grep -qxF "$2" "$1" || echo "$2" | sudo tee -a "$1" >/dev/null
}
for pam in login greetd; do
  pam_add /etc/pam.d/$pam "session    optional     pam_gnome_keyring.so auto_start"
  sudo sed -i '/^auth \+optional \+pam_gnome_keyring\.so$/d' /etc/pam.d/$pam
done
sudo sed -i '/^password \+optional \+pam_gnome_keyring\.so$/d' /etc/pam.d/passwd

# SSH agent that asks for key passphrases graphically and can remember them in
# the keyring. .zprofile points SSH_AUTH_SOCK at it.
systemctl --user enable --now gcr-ssh-agent.socket

step 'KeePassXC, browser profiles and policies'
# KeePassXC rewrites its settings and native messaging files in place, so they
# are seeded rather than stowed. The ini turns on browser integration and the
# SSH agent, and leaves Secret Service to gnome-keyring.
kpxc_ini=$HOME/.config/keepassxc/keepassxc.ini
if [[ ! -e $kpxc_ini ]]; then
  mkdir -p "${kpxc_ini%/*}"
  cp keepassxc/keepassxc.ini "$kpxc_ini"
fi
# Brave Origin connects to KeePassXC only while this manifest exists
kpxc_host=$HOME/.config/BraveSoftware/Brave-Origin/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json
if [[ ! -e $kpxc_host ]]; then
  mkdir -p "${kpxc_host%/*}"
  cat >"$kpxc_host" <<'JSON'
{
    "allowed_origins": [
        "chrome-extension://pdffhmdngciaglkoonimfcmckehcpafo/",
        "chrome-extension://oboonakemofpalcgghocfoadofidjkkk/"
    ],
    "description": "KeePassXC integration with native messaging support",
    "name": "org.keepassxc.keepassxc_browser",
    "path": "/usr/bin/keepassxc-proxy",
    "type": "stdio"
}
JSON
fi
# Browser profiles, made before the browser first starts so their folders are known:
# hyprland.lua opens Teams in Profile 1 (Work), WhatsApp and ChatGPT in Default
# (Personal), and links open in Work. Each is "folder|name|avatar|theme colour"
# (the avatar and colour as in brave://settings/manageProfile; an empty colour is
# the default theme).
# Skipped once the browser has a Local State, so existing profiles stay as they are.
seed_profiles() {
  local root=$1 profile dir name avatar colour state='{}'
  shift
  [[ -e "$root/Local State" ]] && return
  for profile in "$@"; do
    IFS='|' read -r dir name avatar colour <<<"$profile"
    mkdir -p "$root/$dir"
    jq -n --arg name "$name" --argjson avatar "$avatar" --arg colour "$colour" '
            { profile: { name: $name, avatar_index: $avatar, using_default_name: false,
                         using_default_avatar: false } }
            + if $colour == "" then {} else
                { browser: { theme: { color_variant2: 1, user_color2: ($colour | tonumber) } },
                  extensions: { theme: { id: "user_color_theme_id" } } } end' \
      >"$root/$dir/Preferences"
    state=$(jq --arg dir "$dir" --arg name "$name" --argjson avatar "$avatar" '
            .profile.info_cache[$dir] = { name: $name, is_using_default_name: false,
                avatar_icon: "chrome://theme/IDR_PROFILE_AVATAR_\($avatar)" }
            | .profile.profiles_order += [$dir]
            | .profile.last_used //= $dir' <<<"$state")
  done
  printf '%s\n' "$state" >"$root/Local State"
}
seed_profiles "$HOME/.config/BraveSoftware/Brave-Origin" \
  'Default|Personal|26|' \
  'Profile 1|Work|81|-16748936' \
  'Profile 2|Misc|89|-1714692'
# Browser policies (browser-policies/), merged by Brave from its managed dir.
# common.json: Google's AI features off (Gemini, AI Mode, Lens, Help me
# write, the on-device model), no telemetry or Privacy Sandbox ad tracking, no
# promotions, and no password manager of their own since KeePassXC is it.
# brave.json: it stops asking to be the default browser, and KeePassXC-Browser and
# Vimium from the Web Store (removable only here).
# Also Microsoft's sign-in cookies across sites and Teams' popups: Shields would
# block Teams' background token renewal, which stops incoming messages and keeps
# asking to sign in again, with a Sign in button whose popup never opens.
sudo install -Dm644 browser-policies/common.json /etc/brave/policies/managed/dotfiles-common.json
sudo install -Dm644 browser-policies/brave.json /etc/brave/policies/managed/dotfiles.json
# Chrome gets common.json too. chrome.json: one profile (Default) with no way to add
# others or a guest, no default-browser nagging, and Claude in Chrome from the Web
# Store. Claude Code writes the extension's native messaging manifest into
# ~/.config/google-chrome itself.
sudo install -Dm644 browser-policies/common.json /etc/opt/chrome/policies/managed/dotfiles-common.json
sudo install -Dm644 browser-policies/chrome.json /etc/opt/chrome/policies/managed/dotfiles.json

step 'Default apps'
# Links and web pages open in Brave Origin, always in its Work profile
# (brave-origin-links.desktop; the launcher's Brave keeps the profile last used).
# The profile goes through this wrapper: xdg-open, outside a desktop it knows,
# splits Exec= on spaces and ignores quotes, so "Profile 1" can't be passed there.
sudo install -Dm755 /dev/stdin /usr/local/bin/brave-origin-work <<'SH'
#!/bin/sh
exec brave-origin '--profile-directory=Profile 1' "$@"
SH
xdg-mime default brave-origin-links.desktop x-scheme-handler/http x-scheme-handler/https \
  text/html application/xhtml+xml
# Folders open in Nautilus (xdg-open, Brave's "Show in folder")
xdg-mime default org.gnome.Nautilus.desktop inode/directory
# PDFs open in Papers (GNOME's GTK 4 viewer, so it takes the Nord gtk.css)
xdg-mime default org.gnome.Papers.desktop application/pdf
# Images open in imv
xdg-mime default imv.desktop image/png image/jpeg image/gif image/webp image/bmp image/tiff

step 'Icon themes'
# Papirus icons for GTK apps, folders in Nord blue-grey (Papirus-Light shares them)
yay -S --needed --noconfirm papirus-folders
sudo papirus-folders -C nordic --theme Papirus-Dark
# The fuzzel launcher uses Nordzy's Nord-coloured app icons instead, through the
# Nordzy-Launcher-* themes in icons/, which fall back to Papirus. Only the two variants
# we use, from the release; the AUR package builds all 18 (~1 GB, many minutes).
pacman -Q nordzy-icon-theme &>/dev/null && sudo pacman -Rns --noconfirm nordzy-icon-theme
nordzy_version=1.8.7
icon_dir=$HOME/.local/share/icons
mkdir -p "$icon_dir"
while read -r theme sha256; do
  [[ $(cat "$icon_dir/$theme/.version" 2>/dev/null) == "$nordzy_version" ]] && continue
  tarball=$(mktemp)
  curl -fsSL "https://github.com/alvatip/Nordzy-icon/releases/download/$nordzy_version/$theme.tar.gz" -o "$tarball"
  sha256sum --quiet -c <<<"$sha256  $tarball"
  rm -rf "${icon_dir:?}/$theme"
  tar -xzf "$tarball" -C "$icon_dir"
  echo "$nordzy_version" >"$icon_dir/$theme/.version"
  rm -f "$tarball"
done <<'NORDZY'
Nordzy 38c346bc4de165b79d5b678284b63cc0fa058dccea29ec1b6fabea7117d7b8ad
Nordzy-dark ad752b5ce70577408431734fc8004f928a00027a8fce6dd131ae2d0c3dc82069
NORDZY
# Icons for the apps Nordzy lacks (stow won't link outside the repo, so they're made here)
for variant in Light:Nordzy Dark:Nordzy-dark; do
  dir=$icon_dir/Nordzy-Launcher-${variant%%:*}/apps/scalable
  src=$icon_dir/${variant#*:}/apps/scalable
  mkdir -p "$dir"
  while read -r name icon; do
    ln -sfn "$src/$icon.svg" "$dir/$name.svg"
  done <<'ICONS'
brave-origin brave
cliamp elisa
org.gnome.Papers accessories-document-viewer
multimedia-photo-viewer accessories-image-viewer
preferences-desktop-keyboard-shortcuts org.xfce.settings.keyboard
ICONS
done
step 'Light/dark theme'
# Light or dark: darkman (started by Hyprland) runs scripts/theme at sunrise and
# sunset. Dark until it first does; this also creates fuzzel's theme.ini, which
# fuzzel won't start without.
[[ -e $HOME/.config/fuzzel/theme.ini ]] || "$HOME/.config/hypr/scripts/theme" dark

if [[ -n $machine ]]; then
  section machine "Machine: $machine"
  step 'Hyprland overrides'
  src=machines/$machine.lua
  dst=$HOME/.config/hypr/local.lua
  if [[ -e $dst ]] && ! cmp -s "$src" "$dst"; then
    warn "${dst/#"$HOME"/\~} differs from $src; left alone"
  else
    cp "$src" "$dst"
  fi
  # Display modes to pick from in the bar, for a screen Hyprland can't see the size of
  if [[ -f machines/$machine.display-modes ]]; then
    cp "machines/$machine.display-modes" "$HOME/.config/hypr/display-modes"
  fi
  # Log lines the health check (scripts/healthcheck) leaves out: the machine's known noise
  if [[ -f machines/$machine.healthcheck-ignore ]]; then
    install -Dm644 "machines/$machine.healthcheck-ignore" "$HOME/.config/healthcheck/ignore"
  fi
  # The login screen's monitors, if the machine needs them set
  if [[ -f machines/$machine.greeter.lua ]]; then
    step 'Login screen monitors'
    sudo install -Dm644 "machines/$machine.greeter.lua" /etc/greetd/local.lua
  fi
  # Key remaps the machine's keyboard needs, applied to keyboards already plugged in
  if [[ -f machines/$machine.hwdb ]] && ! cmp -s "machines/$machine.hwdb" /etc/udev/hwdb.d/90-machine.hwdb; then
    step 'Keyboard remaps'
    sudo install -Dm644 "machines/$machine.hwdb" /etc/udev/hwdb.d/90-machine.hwdb
    sudo systemd-hwdb update
    sudo udevadm trigger --subsystem-match=input --action=change
  elif [[ ! -f machines/$machine.hwdb && -e /etc/udev/hwdb.d/90-machine.hwdb ]]; then
    # The machine's remaps were dropped from the repo: remove them here too
    step 'Keyboard remaps (removing)'
    sudo rm /etc/udev/hwdb.d/90-machine.hwdb
    sudo systemd-hwdb update
    sudo udevadm trigger --subsystem-match=input --action=change
  fi
fi

# NetworkManager takes over from systemd-networkd and iwd (the bar's network dropdown
# needs it). Last, since the switch drops the connection for a few seconds.
if ! systemctl is-enabled --quiet NetworkManager.service; then
  section network Network
  step 'Wi-Fi networks from iwd'
  # Not traced: the log would get the Wi-Fi passwords
  { set +x; } 2>/dev/null
  # Wi-Fi networks iwd saved (archinstall's Wi-Fi option) become NetworkManager
  # connections first, so a machine on Wi-Fi comes back online. iwd names each file
  # after the SSID, or =<hex of the SSID> when it has other characters.
  while IFS= read -r -d '' -u 4 file; do
    name=${file##*/}
    name=${name%.*}
    ssid=$name
    [[ $name == =* ]] && ssid=$(printf '%b' "$(sed 's/../\\x&/g' <<<"${name#=}")")
    security=()
    if [[ $file == *.psk ]]; then
      psk=$(sudo sed -n 's/^Passphrase=//p' "$file")
      [[ -n $psk ]] || psk=$(sudo sed -n 's/^PreSharedKey=//p' "$file")
      [[ -n $psk ]] || continue
      security=(wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$psk")
    fi
    nm_file="/etc/NetworkManager/system-connections/iwd-$name.nmconnection"
    sudo test -e "$nm_file" && continue
    nmcli --offline connection add type wifi con-name "$ssid" ssid "$ssid" "${security[@]}" |
      sudo install -Dm600 /dev/stdin "$nm_file"
  done 4< <(sudo find /var/lib/iwd -maxdepth 1 \( -name '*.psk' -o -name '*.open' \) -print0 2>/dev/null)
  set -x

  step 'Switching to NetworkManager'
  # networkd comes with sockets that restart it, so they all stop in one go
  # (stopping only the service fails)
  sudo systemctl disable systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service
  sudo systemctl stop 'systemd-networkd*'
  # iwd and NetworkManager's wpa_supplicant can't share the Wi-Fi card
  if [[ -e /usr/lib/systemd/system/iwd.service ]]; then
    sudo systemctl disable --now iwd.service
  fi
  sudo systemctl enable --now NetworkManager.service
  if ! nm-online -q -t 30; then
    warn "No network after the switch to NetworkManager; connect with nmtui (enterprise and WPA3-only Wi-Fi aren't carried over from iwd)"
  fi
fi

finish
