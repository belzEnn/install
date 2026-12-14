window-padding-y = 10
GHOST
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
if [[ $(getent passwd "$USER_NAME" | cut -d: -f7) != /usr/bin/zsh ]]; then sudo chsh -s /usr/bin/zsh "$USER_NAME"; fi
info 'Install Rust stable for the current user'
rustup toolchain install stable --profile default
rustup default stable
rustup component add rustfmt clippy --toolchain stable
info 'Configure ZRAM and enable services for next boot'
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
sudo systemctl enable NetworkManager.service bluetooth.service power-profiles-daemon.service fstrim.timer systemd-timesyncd.service
# Socket activation / D-Bus activation handle PipeWire, WirePlumber and UPower.
# Enable user units on disk without requiring a user bus in this TTY.
systemctl --user --no-reload enable pipewire.socket pipewire-pulse.socket wireplumber.service gnome-keyring-daemon.socket
info 'Configure native Noctalia Greeter'
command -v noctalia-greeter-session >/dev/null || fail 'Noctalia Greeter session wrapper not found.'
# Preserve the original greetd file and all its other sections/keys. No autologin added.
# Use Python tomllib to verify the candidate before replacing the system config.
sudo python - /etc/greetd/config.toml "$STAMP" "$(command -v noctalia-greeter-session)" <<'PY'
import pathlib, re, sys, shutil, tomllib, json, subprocess
p = pathlib.Path(sys.argv[1]); stamp = sys.argv[2]; wrapper = sys.argv[3]
old = p.read_text() if p.exists() else ''
data = tomllib.loads(old)
if 'initial_session' in data:
    raise SystemExit('Existing greetd autologin found: remove it manually if you want normal password login.')
section = data.get('default_session', {})
user = section.get('user', 'greeter')
if user != 'greeter':
    raise SystemExit('Nonstandard greetd account detected; configure its state directory manually before switching.')
subprocess.run(['id', user], check=True, stdout=subprocess.DEVNULL)
new = old
m = re.search(r'(?m)^\s*\[default_session\][ \t]*(?:#.*)?$', old)
if m:
    end = re.search(r'(?m)^\s*\[', old[m.end():])
    stop = m.end() + end.start() if end else len(old)
    body = old[m.end():stop]
    for key, val in [('command', wrapper), ('user', user)]:
        line = f'{key} = {json.dumps(val)}'
        pat = rf'(?m)^[ \t]*{key}[ \t]*=.*$'
        if re.search(pat, body): body = re.sub(pat, lambda _: line, body, count=1)
        else: body = body.rstrip() + '\n' + line + '\n'
    new = old[:m.end()] + body.rstrip() + '\n\n' + old[stop:].lstrip('\n')
else:
    new = old.rstrip() + '\n\n[default_session]\n' + f'command = {json.dumps(wrapper)}\nuser = {json.dumps(user)}\n'
assert tomllib.loads(new)['default_session']['command'] == wrapper
if new != old:
    if p.exists(): shutil.copy2(p, str(p) + '.arch-setup-' + stamp + '.bak')
    p.write_text(new)
PY
sudo systemd-tmpfiles --create noctalia-greeter.conf
sudo noctalia-greeter-apply-appearance --setup-system
# GNOME Keyring unlock on password login (optional PAM entries, not auth requirements).
if [[ -f /etc/pam.d/greetd ]] && ! grep -q pam_gnome_keyring.so /etc/pam.d/greetd; then
  backup_root /etc/pam.d/greetd
  printf '\nauth       optional     pam_gnome_keyring.so\nsession    optional     pam_gnome_keyring.so auto_start\n' | sudo tee -a /etc/pam.d/greetd >/dev/null
fi
# Do not stop an active login manager; changes take effect at reboot.
for dm in sddm.service gdm.service lightdm.service lxdm.service cutefish-dm.service ly.service; do
  if systemctl is-enabled --quiet "$dm" 2>/dev/null; then sudo systemctl disable "$dm"; fi
done
# Refuse to replace an unknown display manager symlink.
if [[ -L /etc/systemd/system/display-manager.service ]]; then
  current=$(basename "$(readlink /etc/systemd/system/display-manager.service)")
  [[ $current == greetd.service ]] || fail "Another display manager remains enabled: $current. Disable it before rerunning."
fi
sudo systemctl enable greetd.service
sudo systemctl set-default graphical.target
# Install AUR apps last, so an individual build failure doesn't block the usable desktop.
FAILED_AUR=()
if (( ! SKIP_AUR )); then
  info 'Install AUR helper and community packages'
  if ! command -v yay >/dev/null; then
    git clone https://aur.archlinux.org/yay-bin.git "$TMP/yay-bin"
    if (( ! YES )); then
      printf '\nReview yay-bin build recipe:\n'; cat "$TMP/yay-bin/PKGBUILD"
      read -r -p 'Build yay-bin? [y/N] ' answer
      [[ $answer =~ ^[Yy]$ ]] || fail 'AUR helper declined; desktop setup already completed.'
    fi
    (cd "$TMP/yay-bin" && makepkg -si "${PAC[@]}")
  fi
  for p in "${AUR[@]}"; do
    info "AUR: $p"
    if ! yay -S "${YAY_FLAGS[@]}" "$p"; then FAILED_AUR+=("$p"); warn "AUR installation failed: $p"; fi
  done
else
  warn 'AUR skipped by request: VS Code, Codex Desktop, AyuGram, Spotify, Spicetify not installed.'
fi
info 'Installation summary'
printf 'Log: %s\n' "$LOG"
printf 'Desktop: Niri + Noctalia + Luciole + Ghostty + greetd.\n'
printf 'Reboot manually: sudo reboot\n'
printf 'If login fails: Ctrl+Alt+F3, log in, run journalctl -b -u greetd; or sudo systemctl disable --now greetd.\n'
printf 'After login: Super+Enter terminal; Super+Space launcher; Super+E files; Super+L lock.\n'
printf 'For an NVIDIA game in Steam: prime-run gamemoderun mangohud %%command%%\n'
printf 'Steam downloads Proton on demand. Spotify/Spicetify first-run setup and account logins are manual.\n'
if ((${#FAILED_AUR[@]})); then printf 'AUR failures (rerun or install separately): %s\n' "${FAILED_AUR[*]}" >&2; exit 1; fi
printf 'Done. No automatic reboot.\n'
