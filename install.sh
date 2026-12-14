#!/usr/bin/env bash
# Arch Linux + Niri + Noctalia v5
# Run as regular user on installed Arch Linux.

set -Eeuo pipefail
umask 022

YES=0 SKIP_AUR=0 DRY=0

for arg in "$@"; do
  case "$arg" in
    --yes|-y) YES=1;;
    --skip-aur) SKIP_AUR=1;;
    --dry-run) DRY=1;;
    --help|-h)
      echo "Usage: bash install.sh [--yes] [--skip-aur] [--dry-run]"
      exit 0;;
    *) printf 'Unknown option: %s\n' "$arg" >&2; exit 2;;
  esac
done

CORE=(
  base-devel git curl ca-certificates
  python sudo pciutils python-pip
  python-virtualenv uv
)

DESKTOP=(
  niri noctalia noctalia-greeter greetd luciole ghostty
  xwayland-satellite
  xdg-desktop-portal
  xdg-desktop-portal-gnome
  xdg-desktop-portal-gtk
  xdg-utils xdg-user-dirs shared-mime-info
  gvfs gvfs-mtp gvfs-smb polkit accountsservice
  gnome-keyring libsecret dconf gsettings-desktop-schemas
  qt6-wayland qt5-wayland
  wl-clipboard libnotify brightnessctl
  zsh starship zsh-autosuggestions zsh-syntax-highlighting
  noto-fonts noto-fonts-emoji noto-fonts-cjk
  ttf-fira-code ttf-jetbrains-mono-nerd
  papirus-icon-theme adwaita-icon-theme
  adwaita-cursors adw-gtk-theme
)

SYSTEM=(
  linux-firmware amd-ucode
  mesa vulkan-radeon vulkan-icd-loader
  vulkan-tools mesa-utils
  lib32-mesa lib32-vulkan-radeon lib32-vulkan-icd-loader
  pipewire pipewire-audio pipewire-alsa
  pipewire-pulse pipewire-jack wireplumber alsa-utils
  networkmanager wpa_supplicant
  bluez bluez-utils blueman
  power-profiles-daemon upower
  zram-generator util-linux
  dosfstools exfatprogs ntfs-3g
)

NVIDIA=(
  nvidia-open nvidia-utils
  lib32-nvidia-utils nvidia-prime
)

APPS=(
  firefox discord qbittorrent
  libreoffice-fresh mpv obs-studio
  gpu-screen-recorder gpu-screen-recorder-ui
  ffmpeg
)

DEV=(
  github-cli rustup nodejs npm
)

GAMES=(
  steam gamemode lib32-gamemode
  mangohud lib32-mangohud
)

UTILS=(
  btop fastfetch fzf fd ripgrep
  zoxide ncdu zip unzip 7zip
  unrar tar lazygit
)

AUR_HELPER=yay-bin

AUR=(
  visual-studio-code-bin
  codex-desktop
  ayugram-desktop-bin
  spotify
  spicetify-cli
)

EXTRAS=(
  libva-nvidia-driver
  lib32-pipewire
  lib32-alsa-plugins
)

if (( DRY )); then
  for group in CORE DESKTOP SYSTEM NVIDIA APPS DEV GAMES UTILS AUR EXTRAS; do
    if [[ $group == AUR ]] && (( SKIP_AUR )); then
      printf 'AUR: skipped\n'
      continue
    fi
    declare -n list="$group"
    printf '%s (%s): %s\n' "$group" "${#list[@]}" "${list[*]}"
    unset -n list
  done
  if (( ! SKIP_AUR )); then
    printf 'AUR helper: %s\n' "$AUR_HELPER"
  fi
  printf '\nNVIDIA: prebuilt modules, no DKMS.\nNo changes made.\n'
  exit 0
fi

fail() {
  printf '\nERROR: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '\n==> %s\n' "$*"
}

warn() {
  printf 'WARNING: %s\n' "$*" >&2
}

[[ $EUID != 0 ]] || fail 'Run bash install.sh without sudo.'
[[ -r /etc/os-release ]] || fail 'Cannot identify OS.'

. /etc/os-release

[[ ${ID:-} == arch && $(uname -m) == x86_64 ]] \
  || fail 'Requires Arch Linux x86_64.'

[[ ! -e /run/archiso/bootmnt && $(ps -p 1 -o comm=) == systemd ]] \
  || fail 'Boot the installed system first.'

command -v sudo >/dev/null \
  || fail 'Install/configure sudo first.'

[[ -t 0 ]] \
  || fail 'Run from an interactive terminal.'

USER_NAME=$(id -un)
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}

mkdir -p "$STATE/arch-setup"

LOG="$STATE/arch-setup/install-$(date +%Y%m%d-%H%M%S).log"

exec > >(tee -a "$LOG") 2>&1

trap 'rc=$?; printf "\nFAILED at line %s (exit %s). Log: %s\n" "$LINENO" "$rc" "$LOG" >&2' ERR

TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT

STAMP=$(date +%Y%m%d-%H%M%S)

backup_root() {
  sudo cp -a -- "$1" "$1.arch-setup-$STAMP.bak"
}

write_new() {
  local dest=$1
  mkdir -p "$(dirname "$dest")"
  if [[ -e $dest || -L $dest ]]; then
    cat >/dev/null
    info "Preserving $dest"
  else
    cat > "$dest"
  fi
}

PAC=(--needed)
YAY_FLAGS=(--needed)

if (( YES )); then
  PAC+=(--noconfirm)
  YAY_FLAGS+=(--noconfirm --nodiffmenu --noeditmenu)
fi

info "Target: $USER_NAME | Log: $LOG"

printf 'This upgrades Arch and installs the desktop and applications.\n'
printf 'Existing user configs are preserved.\n'

if (( ! SKIP_AUR )); then
  printf 'AUR packages are community-maintained. Review PKGBUILDs.\n'
fi

if (( ! YES )); then
  read -r -p 'Continue? [y/N] ' answer
  [[ $answer =~ ^[Yy]$ ]] || exit 0
fi

sudo -v

# Enable multilib

if ! pacman-conf --repo-list | grep -qx multilib; then
  info 'Enable multilib'
  backup_root /etc/pacman.conf

  if grep -Eq '^#[[:space:]]*\[multilib\][[:space:]]*$' /etc/pacman.conf; then
    sudo sed -i -E '/^#[[:space:]]*\[multilib\][[:space:]]*$/ {s/^#[[:space:]]*//; n; s/^#[[:space:]]*(Include[[:space:]]*=)/\1/;}' /etc/pacman.conf
  else
    printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' \
      | sudo tee -a /etc/pacman.conf >/dev/null
  fi
fi

pacman-conf --repo-list | grep -qx multilib \
  || fail 'multilib is not enabled.'

# System upgrade and basic packages

info 'Full system upgrade and base tools'

sudo pacman -Syu "${PAC[@]}" "${CORE[@]}"

# NVIDIA open modules

if lspci -nn | grep -Ei 'VGA|3D controller|Display controller' | grep -i NVIDIA >/dev/null; then

  info 'NVIDIA detected: installing prebuilt open kernel modules'

  NVIDIA=(nvidia-utils lib32-nvidia-utils nvidia-prime)
  MODULES=()

  for kernel in linux linux-lts; do
    if pacman -Q "$kernel" >/dev/null 2>&1; then
      case "$kernel" in
        linux) MODULES+=(nvidia-open);;
        linux-lts) MODULES+=(nvidia-open-lts);;
      esac
    fi
  done

  for kernel in linux-zen linux-hardened linux-rt linux-rt-lts; do
    if pacman -Q "$kernel" >/dev/null 2>&1; then
      fail "Kernel $kernel requires a different NVIDIA module strategy."
    fi
  done

  ((${#MODULES[@]})) \
    || fail 'No linux or linux-lts kernel installed.'

  if pacman -Q nvidia-open-dkms >/dev/null 2>&1; then
    fail 'Existing nvidia-open-dkms detected. Migrate drivers manually.'
  fi

  NVIDIA+=("${MODULES[@]}")

else

  warn 'No NVIDIA GPU detected. Skipping NVIDIA packages.'
  NVIDIA=()
  EXTRAS=(lib32-pipewire lib32-alsa-plugins)

fi

# Check package availability

required=(
  "${DESKTOP[@]}"
  "${SYSTEM[@]}"
  "${NVIDIA[@]}"
  "${APPS[@]}"
  "${DEV[@]}"
  "${GAMES[@]}"
  "${UTILS[@]}"
)

missing=()

for p in "${required[@]}"; do
  pacman -Si "$p" >/dev/null 2>&1 || missing+=("$p")
done

((${#missing[@]} == 0)) \
  || fail "Required packages missing: ${missing[*]}"

for p in "${EXTRAS[@]}"; do
  if pacman -Si "$p" >/dev/null 2>&1; then
    required+=("$p")
  else
    warn "Optional package unavailable: $p"
  fi
done

info 'Install desktop, drivers, apps, developer tools and games'

sudo pacman -S "${PAC[@]}" "${required[@]}"

# Niri configuration

info 'Configure Niri'

write_new "$CONFIG/niri/config.kdl" <<'KDL'
input {
    keyboard {
        xkb {
            layout "us,ua,ru"
            options "grp:alt_shift_toggle"
        }
    }
    touchpad {
        tap
        natural-scroll
    }
}

layout {
    gaps 8
    center-focused-column "never"
    default-column-width {
        proportion 0.5;
    }
    focus-ring {
        width 2
        active-color "#89b4fa"
        inactive-color "#45475a"
    }
}

cursor {
    xcursor-theme "Adwaita"
    xcursor-size 24
}

prefer-no-csd

spawn-at-startup "noctalia"

window-rule {
    geometry-corner-radius 12
    clip-to-geometry true
}

window-rule {
    match app-id="^dev\\.noctalia\\.Noctalia$"
    open-floating true
}

debug {
    honor-xdg-activation-with-invalid-serial
}

binds {
    Mod+Shift+Slash { show-hotkey-overlay; }

    Mod+Return { spawn "ghostty"; }
    Mod+E { spawn "luciole"; }
    Mod+B { spawn "firefox"; }

    Mod+Space { spawn "noctalia" "msg" "panel-toggle" "launcher"; }
    Mod+S { spawn "noctalia" "msg" "panel-toggle" "control-center"; }
    Mod+Shift+Comma { spawn "noctalia" "msg" "settings-toggle"; }
    Mod+L { spawn "noctalia" "msg" "session" "lock"; }

    Mod+Q { close-window; }
    Mod+Tab { toggle-overview; }

    Mod+Left { focus-column-left; }
    Mod+Right { focus-column-right; }
    Mod+Up { focus-window-up; }
    Mod+Down { focus-window-down; }

    Mod+Shift+Left { move-column-left; }
    Mod+Shift+Right { move-column-right; }
    Mod+Shift+Up { move-window-up; }
    Mod+Shift+Down { move-window-down; }

    Mod+Page_Up { focus-workspace-up; }
    Mod+Page_Down { focus-workspace-down; }

    Mod+Shift+Page_Up { move-column-to-workspace-up; }
    Mod+Shift+Page_Down { move-column-to-workspace-down; }

    Mod+1 { focus-workspace 1; }
    Mod+2 { focus-workspace 2; }
    Mod+3 { focus-workspace 3; }
    Mod+4 { focus-workspace 4; }
    Mod+5 { focus-workspace 5; }
    Mod+6 { focus-workspace 6; }
    Mod+7 { focus-workspace 7; }
    Mod+8 { focus-workspace 8; }
    Mod+9 { focus-workspace 9; }

    Mod+Shift+1 { move-column-to-workspace 1; }
    Mod+Shift+2 { move-column-to-workspace 2; }
    Mod+Shift+3 { move-column-to-workspace 3; }
    Mod+Shift+4 { move-column-to-workspace 4; }
    Mod+Shift+5 { move-column-to-workspace 5; }
    Mod+Shift+6 { move-column-to-workspace 6; }
    Mod+Shift+7 { move-column-to-workspace 7; }
    Mod+Shift+8 { move-column-to-workspace 8; }
    Mod+Shift+9 { move-column-to-workspace 9; }

    Mod+F { maximize-column; }
    Mod+Shift+F { fullscreen-window; }
    Mod+R { switch-preset-column-width; }

    Mod+V { toggle-window-floating; }
    Mod+Shift+V { switch-focus-between-floating-and-tiling; }

    Mod+Minus { set-column-width "-10%"; }
    Mod+Equal { set-column-width "+10%"; }

    Mod+WheelScrollDown cooldown-ms=150 { focus-workspace-down; }
    Mod+WheelScrollUp cooldown-ms=150 { focus-workspace-up; }

    Print { spawn "noctalia" "msg" "screenshot-region"; }
    Shift+Print { spawn "noctalia" "msg" "screenshot-fullscreen"; }
    Ctrl+Print { screenshot; }

    XF86AudioRaiseVolume allow-when-locked=true {
        spawn "noctalia" "msg" "volume-up";
    }

    XF86AudioLowerVolume allow-when-locked=true {
        spawn "noctalia" "msg" "volume-down";
    }

    XF86AudioMute allow-when-locked=true {
        spawn "noctalia" "msg" "volume-mute";
    }

    XF86MonBrightnessUp allow-when-locked=true {
        spawn "noctalia" "msg" "brightness-up";
    }

    XF86MonBrightnessDown allow-when-locked=true {
        spawn "noctalia" "msg" "brightness-down";
    }

    Mod+Shift+E { quit; }
}
KDL

niri validate

# Noctalia configuration

info 'Configure Noctalia'

mkdir -p "$CONFIG/noctalia"

if ! compgen -G "$CONFIG/noctalia/*.toml" >/dev/null && [[ ! -e "$STATE/noctalia/settings.toml" ]]; then

  write_new "$CONFIG/noctalia/10-arch-setup.toml" <<'TOML'
[shell]
polkit_agent = true

[theme]
mode = "dark"

[lockscreen]
enabled = true
lock_before_suspend = true

[idle.behavior.lock]
timeout = 600
action = "lock"
enabled = true

[idle.behavior.screen-off]
timeout = 900
action = "screen_off"
enabled = true
TOML

else
  info 'Preserving existing Noctalia settings.'
fi

noctalia config validate

# Desktop portals

if [[ -f /usr/share/xdg-desktop-portal/portals/luciole.portal ]]; then
  PICKER='luciole;gtk'
else
  PICKER=gtk
fi

write_new "$CONFIG/xdg-desktop-portal/niri-portals.conf" <<PORTAL
[preferred]
default=gnome;gtk;
org.freedesktop.impl.portal.Access=gtk;
org.freedesktop.impl.portal.Notification=gtk;
org.freedesktop.impl.portal.FileChooser=$PICKER;
org.freedesktop.impl.portal.ScreenCast=gnome
org.freedesktop.impl.portal.Screenshot=gnome
org.freedesktop.impl.portal.RemoteDesktop=gnome
org.freedesktop.impl.portal.Secret=gnome-keyring
PORTAL

xdg-user-dirs-update

xdg-mime default dev.noctalia.luciole.desktop inode/directory \
  || warn 'Set Luciole as default file manager manually.'

xdg-settings set default-web-browser firefox.desktop \
  || warn 'Set Firefox as default browser manually.'

# GTK appearance

write_new "$CONFIG/gtk-3.0/settings.ini" <<'GTK'
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-cursor-theme-name=Adwaita
gtk-font-name=Noto Sans 10
gtk-application-prefer-dark-theme=true
GTK

# Ghostty terminal

write_new "$CONFIG/ghostty/config" <<'GHOST'
font-family = JetBrainsMono Nerd Font
font-size = 12
window-padding-x = 10
window-padding-y = 10
GHOST

# Zsh and Starship

info 'Configure Zsh and Starship'

write_new "$HOME/.zshrc" <<'ZSH'
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

HISTFILE="$HOME/.zsh_history"
HISTSIZE=10000
SAVEHIST=10000

setopt appendhistory hist_ignore_dups

autoload -Uz compinit && compinit
bindkey -e

[[ -r /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh ]] && source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh

command -v zoxide >/dev/null && eval "$(zoxide init zsh)"
command -v starship >/dev/null && eval "$(starship init zsh)"

[[ -r /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] && source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
ZSH

if [[ $(getent passwd "$USER_NAME" | cut -d: -f7) != /usr/bin/zsh ]]; then
  sudo chsh -s /usr/bin/zsh "$USER_NAME"
fi

# Rust

info 'Install Rust stable'

rustup toolchain install stable --profile default
rustup default stable
rustup component add rustfmt clippy --toolchain stable

# ZRAM

info 'Configure ZRAM'

if [[ ! -e /etc/systemd/zram-generator.conf && ! -d /etc/systemd/zram-generator.conf.d ]]; then

  sudo tee /etc/systemd/zram-generator.conf >/dev/null <<'ZRAM'
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
swap-priority = 100
ZRAM

else
  info 'Preserving existing zram-generator config.'
fi

# System services

info 'Enable system services'

sudo systemctl enable \
  NetworkManager.service \
  bluetooth.service \
  power-profiles-daemon.service \
  fstrim.timer \
  systemd-timesyncd.service

systemctl --user --no-reload enable \
  pipewire.socket \
  pipewire-pulse.socket \
  wireplumber.service \
  gnome-keyring-daemon.socket

# Noctalia Greeter

info 'Configure Noctalia Greeter'

command -v noctalia-greeter-session >/dev/null \
  || fail 'Noctalia Greeter session wrapper not found.'

sudo python - /etc/greetd/config.toml "$STAMP" "$(command -v noctalia-greeter-session)" <<'PY'
import pathlib
import re
import sys
import shutil
import tomllib
import json
import subprocess

p = pathlib.Path(sys.argv[1])
stamp = sys.argv[2]
wrapper = sys.argv[3]

old = p.read_text() if p.exists() else ''
data = tomllib.loads(old)

if 'initial_session' in data:
    raise SystemExit('Existing greetd autologin found.')

section = data.get('default_session', {})
user = section.get('user', 'greeter')

if user != 'greeter':
    raise SystemExit('Nonstandard greetd account detected.')

subprocess.run(
    ['id', user],
    check=True,
    stdout=subprocess.DEVNULL
)

new = old

m = re.search(
    r'(?m)^\s*\[default_session\][ \t]*(?:#.*)?$',
    old
)

if m:
    end = re.search(r'(?m)^\s*\[', old[m.end():])
    stop = m.end() + end.start() if end else len(old)
    body = old[m.end():stop]

    for key, val in [('command', wrapper), ('user', user)]:
        line = f'{key} = {json.dumps(val)}'
        pat = rf'(?m)^[ \t]*{key}[ \t]*=.*$'

        if re.search(pat, body):
            body = re.sub(pat, lambda _: line, body, count=1)
        else:
            body = body.rstrip() + '\n' + line + '\n'

    new = old[:m.end()] + body.rstrip() + '\n\n' + old[stop:].lstrip('\n')

else:
    new = old.rstrip() + '\n\n[default_session]\n'
    new += f'command = {json.dumps(wrapper)}\n'
    new += f'user = {json.dumps(user)}\n'

assert tomllib.loads(new)['default_session']['command'] == wrapper

if new != old:
    if p.exists():
        shutil.copy2(p, str(p) + '.arch-setup-' + stamp + '.bak')
    p.write_text(new)
PY

sudo systemd-tmpfiles --create noctalia-greeter.conf
sudo noctalia-greeter-apply-appearance --setup-system

# GNOME Keyring PAM integration

if [[ -f /etc/pam.d/greetd ]] && ! grep -q pam_gnome_keyring.so /etc/pam.d/greetd; then

  backup_root /etc/pam.d/greetd

  printf '\nauth       optional     pam_gnome_keyring.so\nsession    optional     pam_gnome_keyring.so auto_start\n' \
    | sudo tee -a /etc/pam.d/greetd >/dev/null

fi

# Disable other display managers

for dm in \
  sddm.service \
  gdm.service \
  lightdm.service \
  lxdm.service \
  cutefish-dm.service \
  ly.service; do

  if systemctl is-enabled --quiet "$dm" 2>/dev/null; then
    sudo systemctl disable "$dm"
  fi
done

if [[ -L /etc/systemd/system/display-manager.service ]]; then

  current=$(basename "$(readlink /etc/systemd/system/display-manager.service)")

  [[ $current == greetd.service ]] \
    || fail "Another display manager remains enabled: $current"

fi

sudo systemctl enable greetd.service
sudo systemctl set-default graphical.target

# AUR and yay

FAILED_AUR=()

if (( ! SKIP_AUR )); then

  info 'Install yay and AUR applications'

  if ! command -v yay >/dev/null; then

    git clone "https://aur.archlinux.org/${AUR_HELPER}.git" "$TMP/$AUR_HELPER"

    if (( ! YES )); then
      printf '\nReview yay-bin build recipe:\n'
      cat "$TMP/$AUR_HELPER/PKGBUILD"

      read -r -p 'Build yay-bin? [y/N] ' answer

      [[ $answer =~ ^[Yy]$ ]] || fail 'AUR helper declined.'
    fi

    (
      cd "$TMP/$AUR_HELPER"
      makepkg -si "${PAC[@]}"
    )

    command -v yay >/dev/null \
      || fail 'yay installation failed.'

  fi

  for p in "${AUR[@]}"; do

    info "AUR: $p"

    if ! yay -S "${YAY_FLAGS[@]}" "$p"; then
      FAILED_AUR+=("$p")
      warn "AUR installation failed: $p"
    fi

  done

else

  warn 'AUR installation skipped.'

fi

# Summary

info 'Installation summary'

printf 'Log: %s\n' "$LOG"
printf 'Desktop: Niri + Noctalia + Luciole + Ghostty + greetd.\n'
printf 'Reboot manually: sudo reboot\n'
printf 'Terminal: Super+Enter\n'
printf 'Launcher: Super+Space\n'
printf 'File manager: Super+E\n'
printf 'Lock screen: Super+L\n'
printf 'NVIDIA Steam games: prime-run gamemoderun mangohud %%command%%\n'

if ((${#FAILED_AUR[@]})); then
  printf 'AUR failures: %s\n' "${FAILED_AUR[*]}" >&2
  exit 1
fi

printf '\nDone. No automatic reboot.\n'