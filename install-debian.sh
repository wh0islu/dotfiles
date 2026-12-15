#!/usr/bin/env bash
# Complete setup of a Debian machine from this repository.
# Debian adaptation of install-arch.sh: uses apt + an i3/X11 desktop (Debian has no
# Hyprland package), and installs the dev tooling, zsh/starship, fonts, Docker and
# services. Optional --pentest adds the apt-available security tools from
# setup/sectools.sh plus the Go recon tools, impacket and SecLists.
#
# Usage: ./install-debian.sh [--dry-run] [--no-desktop] [--java] [--go] [--rust]
#                            [--extras] [--pentest] [--metasploit]
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./install-debian.sh [OPTIONS]

Default (no flags): i3 desktop + dev base + zsh/starship + fonts + Docker + services.

Options:
  --no-desktop   Skip the i3/polybar/GUI desktop (dev tooling, shell and fonts only).
                 Good for a headless box or a pentest VM where you keep XFCE/GNOME.
  --java         OpenJDK 21 and Maven (for Neovim/jdtls)
  --go           Go (golang-go)
  --rust         Rust (rustc + cargo from Debian; for the latest, use rustup instead)
  --extras       lazygit and Poetry
  --pentest      Security tools: nmap, sqlmap, nikto, hydra, john, hashcat,
                 aircrack-ng, tcpdump/tshark, gobuster, wfuzz, binwalk, radare2,
                 ExifTool, YARA, ... + Go recon tools (subfinder, httpx, dnsx,
                 nuclei, naabu, katana, ffuf, gau, ...), impacket (pipx) and SecLists.
  --metasploit   Metasploit via Rapid7's official installer (adds the Rapid7 apt repo)
  --dry-run      Show the planned packages, links and steps, then exit
  -h, --help     Show this help

Run as your regular user; the script calls sudo when needed.
Target: Debian 13 (trixie) or newer. On Debian 12 some packages (polybar >= 3.7,
newer Neovim) may be too old and are reported but not fatal.
EOF
}

dry_run=false
desktop=true
want_java=false
want_go=false
want_rust=false
want_extras=false
want_pentest=false
want_metasploit=false

for arg in "$@"; do
    case "$arg" in
        --dry-run) dry_run=true ;;
        --no-desktop) desktop=false ;;
        --java) want_java=true ;;
        --go) want_go=true ;;
        --rust) want_rust=true ;;
        --extras) want_extras=true ;;
        --pentest) want_pentest=true ;;
        --metasploit) want_metasploit=true ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$arg" >&2; usage >&2; exit 2 ;;
    esac
done

# --- Sanity checks -----------------------------------------------------------

if [[ "$(id -u)" -eq 0 ]]; then
    echo "Do not run this script as root. Run as a regular user (it uses sudo when needed)." >&2
    exit 1
fi
if ! command -v apt-get >/dev/null 2>&1 || ! command -v sudo >/dev/null 2>&1; then
    echo "This installer requires apt-get and sudo." >&2
    exit 1
fi
if [[ ! -r /etc/os-release ]]; then
    echo "Cannot identify this system: /etc/os-release is missing." >&2
    exit 1
fi
# shellcheck disable=SC1091
source /etc/os-release
case " ${ID:-} ${ID_LIKE:-} " in
    *" debian "*) ;;
    *)
        printf 'This script targets Debian. Detected: %s (%s).\n' \
            "${PRETTY_NAME:-unknown}" "${ID:-unknown}" >&2
        printf 'For Ubuntu/Kali use install-i3-polybar-apt.sh + setup/sectools.sh; for Arch use install-arch.sh.\n' >&2
        exit 1
        ;;
esac

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
warnings=()
log()  { printf '\n\033[1;34m[+]\033[0m %s\n' "$1"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$1" >&2; warnings+=("$1"); }

# --- Package lists -----------------------------------------------------------

# Dev base (always installed).
packages=(
    build-essential make gcc git curl wget unzip tar gzip xz-utils ca-certificates
    sqlite3 ripgrep fzf jq
    python3 python3-pip python3-venv pipx
    neovim nodejs npm
    zsh
)

# i3 / X11 desktop (skipped with --no-desktop).
desktop_packages=(
    i3-wm i3status i3lock picom feh xss-lock dex
    polybar rofi dunst flameshot
    brightnessctl playerctl libnotify-bin xclip xdg-utils papirus-icon-theme
    kitty alacritty
    pipewire pipewire-pulse wireplumber pavucontrol pulseaudio-utils
    network-manager network-manager-gnome
    thunar gvfs tumbler thunar-volman xarchiver
    dconf-cli gsettings-desktop-schemas
    zathura zathura-pdf-poppler
    fontconfig fonts-noto-color-emoji fonts-liberation fonts-cantarell
    psmisc iproute2
)

# Config symlinks (X11 set: no hypr/waybar, which are Wayland-only).
config_dirs=(i3 polybar rofi dunst flameshot zathura nvim kz fontconfig gtk-3.0 gtk-4.0 alacritty)

# Nerd Fonts (same set as install-arch.sh).
fonts=(GeistMono JetBrainsMono FiraCode)
font_version="v3.2.1"

"$desktop" && packages+=("${desktop_packages[@]}")
"$want_java" && packages+=(openjdk-21-jdk maven)
"$want_go" && packages+=(golang-go)
"$want_rust" && packages+=(rustc cargo)
"$want_extras" && packages+=(lazygit)   # Poetry comes via pipx below.

# Pentest apt packages + Go toolchain for the recon tools.
pentest_apt=(
    nmap ncat masscan whois dnsutils net-tools hping3 libpcap-dev
    tcpdump tshark socat mtr-tiny traceroute
    sqlmap nikto hydra john hashcat gobuster wfuzz dirb
    aircrack-ng iw
    binwalk foremost sleuthkit libimage-exiftool-perl yara
    radare2 gdb strace ltrace hexedit
    wireshark
)
pentest_go=(
    github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest
    github.com/projectdiscovery/httpx/cmd/httpx@latest
    github.com/projectdiscovery/dnsx/cmd/dnsx@latest
    github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest
    github.com/projectdiscovery/naabu/v2/cmd/naabu@latest
    github.com/projectdiscovery/katana/cmd/katana@latest
    github.com/projectdiscovery/tlsx/cmd/tlsx@latest
    github.com/projectdiscovery/interactsh/cmd/interactsh-client@latest
    github.com/ffuf/ffuf/v2@latest
    github.com/lc/gau/v2/cmd/gau@latest
    github.com/tomnomnom/waybackurls@latest
    github.com/tomnomnom/assetfinder@latest
)
sectools_bin="${SECTOOLS_HOME:-$HOME/.local/share/sectools}/bin"
seclists_dir="${SECTOOLS_HOME:-$HOME/.local/share/sectools}/wordlists/SecLists"

if "$want_pentest"; then
    packages+=("${pentest_apt[@]}")
    # Go is needed to build the recon tools; add it if not already selected.
    if ! "$want_go"; then packages+=(golang-go); fi
fi

# --- Dry run -----------------------------------------------------------------

if "$dry_run"; then
    echo "Distribution: ${PRETTY_NAME:-$ID}"
    echo
    echo "apt packages:"
    printf '  %s\n' "${packages[*]}"
    echo
    if "$desktop"; then
        echo "Config symlinks (~/.config/<app> -> config/<app>):"
        printf '  %s, starship.toml\n' "${config_dirs[*]}"
    else
        echo "Desktop: skipped (--no-desktop)"
    fi
    echo "Nerd Fonts: ${fonts[*]} ($font_version)"
    echo "Special installs: starship (official script), gh (apt or GitHub repo), prettier (npm), stylua (GitHub binary), ruff (apt or pipx)"
    "$want_extras" && echo "Extras: lazygit (apt), poetry (pipx)"
    if "$want_pentest"; then
        echo
        echo "Pentest Go tools -> $sectools_bin:"
        printf '  %s\n' "${pentest_go[@]}"
        echo "Pentest pipx: impacket"
        echo "SecLists -> $seclists_dir"
    fi
    "$want_metasploit" && echo "Metasploit: Rapid7 official installer (adds Rapid7 apt repo)"
    echo
    echo "--dry-run: no changes made."
    exit 0
fi

sudo -v

# --- Helpers -----------------------------------------------------------------

# Symlink source -> target, backing up any existing target that is not the link.
link() {
    local source="$1" target="$2"
    mkdir -p -- "$(dirname -- "$target")"
    if [[ -L "$target" && "$(readlink -f -- "$target")" == "$(readlink -f -- "$source")" ]]; then
        return
    fi
    if [[ -e "$target" || -L "$target" ]]; then
        local backup="${target}.bak-$(date +%Y%m%d%H%M%S)"
        mv -- "$target" "$backup"
        warn "Backup created: $backup"
    fi
    ln -s -- "$source" "$target"
}

# Keep only packages apt can actually install; report the rest instead of aborting.
filter_available() {
    local pkg candidate out=()
    for pkg in "$@"; do
        candidate=$(LC_ALL=C apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/ {print $2}')
        if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
            out+=("$pkg")
        else
            warn "Package not available in the enabled repositories: $pkg"
        fi
    done
    printf '%s\n' "${out[@]}"
}

has_systemd() { [[ -d /run/systemd/system ]]; }

# --- Install system packages -------------------------------------------------

log "Updating apt package lists..."
sudo apt-get update

# Preseed Wireshark so the package does not open an interactive debconf prompt.
if "$want_pentest"; then
    echo "wireshark-common wireshark-common/install-setuid boolean true" | \
        sudo debconf-set-selections
fi

log "Installing packages..."
mapfile -t install_list < <(filter_available "${packages[@]}")
if ((${#install_list[@]})); then
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${install_list[@]}"
fi

# Optional polybar version gate (the tray needs >= 3.7.0).
if "$desktop"; then
    pv="$(apt-cache policy polybar | awk '$1=="Installed:"{print $2; exit}')"
    if [[ -n "$pv" && "$pv" != "(none)" ]] && ! dpkg --compare-versions "$pv" ge 3.7.0; then
        warn "Polybar $pv is older than 3.7.0; the configured tray may not work. Consider Debian 13+."
    fi
fi

# --- GitHub CLI --------------------------------------------------------------

install_gh() {
    if command -v gh >/dev/null 2>&1; then return; fi
    log "Installing GitHub CLI (gh)..."
    if [[ -n "$(apt-cache policy gh 2>/dev/null | awk '/Candidate:/{print $2}' | grep -v '(none)')" ]]; then
        sudo apt-get install -y gh && return
    fi
    # Not in the Debian repos on this release: use GitHub's official apt repo.
    sudo mkdir -p -m 755 /etc/apt/keyrings
    if curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | \
        sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg >/dev/null; then
        sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | \
            sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
        sudo apt-get update && sudo apt-get install -y gh || warn "Failed to install gh."
    else
        warn "Could not fetch the GitHub CLI keyring; install gh manually."
    fi
}
install_gh

# --- Dev formatters/linters not packaged on Debian ---------------------------

install_dev_tools() {
    # ruff: Debian package if present, otherwise pipx.
    if ! command -v ruff >/dev/null 2>&1; then
        if [[ -n "$(apt-cache policy ruff 2>/dev/null | awk '/Candidate:/{print $2}' | grep -v '(none)')" ]]; then
            sudo apt-get install -y ruff || warn "Failed to install ruff via apt."
        else
            log "Installing ruff via pipx..."
            pipx install ruff >/dev/null 2>&1 || warn "Failed to install ruff via pipx."
        fi
    fi

    # prettier: via npm (not in Debian).
    if ! command -v prettier >/dev/null 2>&1; then
        log "Installing prettier (npm, global)..."
        sudo npm install -g prettier >/dev/null 2>&1 || warn "Failed to install prettier; Neovim's conform.lua can install it via Mason instead."
    fi

    # stylua: prebuilt binary from GitHub releases into ~/.local/bin.
    if ! command -v stylua >/dev/null 2>&1; then
        log "Installing stylua (GitHub release binary)..."
        local url tmp
        url=$(curl -fsSL https://api.github.com/repos/JohnnyMorganz/StyLua/releases/latest 2>/dev/null \
            | grep -o '"browser_download_url": *"[^"]*linux-x86_64\.zip"' | head -1 | cut -d'"' -f4)
        if [[ -n "$url" ]]; then
            tmp="$(mktemp -d)"
            if curl -fsSL "$url" -o "$tmp/stylua.zip" && unzip -qo "$tmp/stylua.zip" -d "$tmp"; then
                mkdir -p "$HOME/.local/bin"
                install -m 755 "$tmp/stylua" "$HOME/.local/bin/stylua" || warn "Failed to install stylua binary."
            else
                warn "Failed to download/extract stylua."
            fi
            rm -rf -- "$tmp"
        else
            warn "Could not resolve the stylua release URL; install it manually."
        fi
    fi
}
install_dev_tools

# --- Poetry (extras) ---------------------------------------------------------

if "$want_extras" && ! command -v poetry >/dev/null 2>&1; then
    log "Installing Poetry via pipx..."
    pipx install poetry >/dev/null 2>&1 || warn "Failed to install Poetry via pipx."
fi
pipx ensurepath >/dev/null 2>&1 || true

# --- Shell: zsh + starship + plugins -----------------------------------------

setup_shell() {
    log "Configuring zsh..."
    if ! grep -qF "$(command -v zsh)" /etc/shells 2>/dev/null; then
        command -v zsh | sudo tee -a /etc/shells >/dev/null
    fi
    if [[ "${SHELL:-}" != "$(command -v zsh)" ]]; then
        sudo chsh -s "$(command -v zsh)" "$USER" || warn "Could not change the default shell to zsh; run: chsh -s $(command -v zsh)"
    fi

    mkdir -p "$HOME/.zsh"
    [[ -d "$HOME/.zsh/zsh-autosuggestions" ]] || \
        git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions "$HOME/.zsh/zsh-autosuggestions"
    [[ -d "$HOME/.zsh/zsh-syntax-highlighting" ]] || \
        git clone --depth 1 https://github.com/zsh-users/zsh-syntax-highlighting "$HOME/.zsh/zsh-syntax-highlighting"
    link "$repo/config/zsh/.zshrc" "$HOME/.zshrc"

    # The .zshrc sources fzf from /usr/share/fzf/, but Debian ships the scripts in
    # /usr/share/doc/fzf/examples/. Bridge them so the keybindings/completion load.
    if [[ -d /usr/share/doc/fzf/examples ]]; then
        sudo mkdir -p /usr/share/fzf
        local f
        for f in key-bindings.zsh completion.zsh; do
            if [[ -f "/usr/share/doc/fzf/examples/$f" && ! -e "/usr/share/fzf/$f" ]]; then
                sudo ln -s "/usr/share/doc/fzf/examples/$f" "/usr/share/fzf/$f"
            fi
        done
    fi

    # starship is not in the Debian repos: official installer into ~/.local/bin.
    if ! command -v starship >/dev/null 2>&1; then
        log "Installing starship (official installer)..."
        mkdir -p "$HOME/.local/bin"
        curl -fsSL https://starship.rs/install.sh | sh -s -- --yes --bin-dir "$HOME/.local/bin" \
            || warn "Failed to install starship; the .zshrc falls back to a simple prompt."
    fi
    link "$repo/config/starship/starship.toml" "$HOME/.config/starship.toml"
}
setup_shell

# --- Fonts -------------------------------------------------------------------

install_fonts() {
    log "Installing Nerd Fonts (${fonts[*]})..."
    local font_dir="$HOME/.local/share/fonts" font zip url
    mkdir -p "$font_dir"
    for font in "${fonts[@]}"; do
        if fc-list | grep -qi "$font Nerd Font"; then continue; fi
        zip="$font_dir/$font.zip"
        url="https://github.com/ryanoasis/nerd-fonts/releases/download/$font_version/$font.zip"
        if wget -q "$url" -O "$zip"; then
            unzip -qo "$zip" -d "$font_dir"
        else
            warn "Failed to download the $font Nerd Font."
        fi
        rm -f -- "$zip"
    done
    fc-cache -f >/dev/null
}
install_fonts

# --- Config symlinks + local scripts (desktop only) --------------------------

link_configs() {
    log "Symlinking configurations into ~/.config..."
    local d script
    for d in "${config_dirs[@]}"; do
        [[ -d "$repo/config/$d" ]] && link "$repo/config/$d" "$HOME/.config/$d"
    done

    log "Symlinking local scripts into ~/.local/bin..."
    mkdir -p "$HOME/.local/bin"
    if [[ -d "$repo/config/local-bin" ]]; then
        for script in "$repo/config/local-bin/"*; do
            [[ -e "$script" ]] && link "$script" "$HOME/.local/bin/$(basename "$script")"
        done
    fi
}

setup_wallpapers() {
    log "Configuring wallpapers..."
    mkdir -p "$HOME/Images/Wallpapers"
    shopt -s nullglob
    local wp
    for wp in "$repo/assets/wallpapers/"*; do
        link "$wp" "$HOME/Images/Wallpapers/$(basename "$wp")"
    done
    shopt -u nullglob
}

setup_gtk_theme() {
    log "Applying the GTK dark theme (Adwaita + Papirus-Dark)..."
    command -v gsettings >/dev/null || return 0
    gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface icon-theme 'Papirus-Dark' 2>/dev/null || true
}

if "$desktop"; then
    link_configs
    setup_wallpapers
    setup_gtk_theme
fi

# --- Docker ------------------------------------------------------------------

setup_docker() {
    if ! command -v docker >/dev/null 2>&1; then
        log "Installing Docker (docker.io + compose plugin)..."
        local docker_pkgs
        mapfile -t docker_pkgs < <(filter_available docker.io docker-compose-v2 containerd)
        if ((${#docker_pkgs[@]})); then
            sudo apt-get install -y "${docker_pkgs[@]}" || { warn "Failed to install Docker."; return; }
        fi
    fi
    log "Adding $USER to the docker group..."
    sudo usermod -aG docker "$USER"
    if has_systemd; then
        sudo systemctl enable --now docker.service 2>/dev/null \
            || sudo systemctl enable --now docker.socket 2>/dev/null \
            || warn "Could not enable the Docker service; enable it later."
    else
        warn "systemd is not running; enable Docker later: sudo systemctl enable --now docker.service"
    fi
}
setup_docker

# --- Directories + services --------------------------------------------------

mkdir -p "$HOME/Developments/Git"

setup_services() {
    if ! has_systemd; then
        warn "systemd is not running; enable later: sudo systemctl enable --now NetworkManager"
        return
    fi
    if "$desktop"; then
        log "Enabling NetworkManager..."
        sudo systemctl enable --now NetworkManager 2>/dev/null || warn "Could not enable NetworkManager."
    fi
}
setup_services

# --- Pentest tools -----------------------------------------------------------

install_pentest() {
    log "Installing pentest Go tools into $sectools_bin ..."
    mkdir -p "$sectools_bin"
    local go_cmd module cgo
    go_cmd="$(command -v go || true)"
    if [[ -z "$go_cmd" ]]; then
        warn "Go is not installed; skipping the Go recon tools."
    else
        for module in "${pentest_go[@]}"; do
            cgo=1   # naabu needs libpcap (CGO); the rest build fine either way.
            if ! env GOBIN="$sectools_bin" CGO_ENABLED="$cgo" GOTOOLCHAIN=auto \
                "$go_cmd" install "$module" 2>/dev/null; then
                warn "Failed to build: ${module%@*}"
            fi
        done
    fi

    log "Installing impacket via pipx..."
    pipx install impacket >/dev/null 2>&1 || warn "Failed to install impacket via pipx."

    if [[ ! -d "$seclists_dir" ]]; then
        log "Cloning SecLists (shallow) into $seclists_dir ..."
        mkdir -p "$(dirname -- "$seclists_dir")"
        git clone --depth 1 https://github.com/danielmiessler/SecLists.git "$seclists_dir" \
            || warn "Failed to clone SecLists."
    fi
}
"$want_pentest" && install_pentest

install_metasploit() {
    if command -v msfconsole >/dev/null 2>&1; then return; fi
    log "Installing Metasploit (Rapid7 official installer)..."
    local tmp; tmp="$(mktemp -d)"
    if curl -fsSL \
        https://raw.githubusercontent.com/rapid7/metasploit-omnibus/master/config/templates/metasploit-framework-wrappers/msfupdate.erb \
        -o "$tmp/msfinstall"; then
        chmod 755 "$tmp/msfinstall"
        sudo "$tmp/msfinstall" || warn "Metasploit installer failed."
    else
        warn "Could not download the Metasploit installer."
    fi
    rm -rf -- "$tmp"
}
"$want_metasploit" && install_metasploit

# --- Summary -----------------------------------------------------------------

echo
echo "Setup complete."
if ((${#warnings[@]} > 0)); then
    echo
    echo "Warnings:"
    printf ' - %s\n' "${warnings[@]}"
fi
echo
echo "Next steps:"
echo " - Log out and back in (or reboot) so the zsh shell and the docker group apply."
if "$desktop"; then
    echo " - Pick i3 at the login screen (SDDM/LightDM/GDM)."
    [[ -e "$HOME/Images/Wallpapers/wall1.png" ]] || \
        echo " - Add ~/Images/Wallpapers/wall1.png for the wallpaper referenced by the i3 config."
fi
if "$want_pentest"; then
    echo " - Pentest tools are on PATH via ~/.local/share/sectools/bin (already added in .zshrc)."
    echo " - naabu SYN scans need root/CAP_NET_RAW; otherwise use its connect scan (-s c)."
    echo " - SecLists wordlists: $seclists_dir"
fi
echo " - Only test systems you are authorized to assess."
