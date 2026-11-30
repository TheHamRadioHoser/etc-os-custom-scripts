#!/bin/bash
set -euo pipefail

# Author: Eric Rouse (VA3FYB)

# --- EDIT THESE if adapting for another program ---
PROGRAM_NAME="wsjtx-official"
APP_SLUG="${PROGRAM_NAME}"
DISPLAY_NAME="WSJT-X (Official)"
LATEST_RELEASE_API="https://api.github.com/repos/WSJTX/wsjtx/releases/latest"
APP_DIR="$HOME/Applications/${APP_SLUG}"
BUILD_DIR="$HOME/Downloads/${APP_SLUG}_build"
WRAPPER_PATH="$APP_DIR/run-${APP_SLUG}.sh"
LOCAL_DESKTOP_FILE="$HOME/.local/share/applications/${APP_SLUG}.desktop"
CONFIG_DIR="$HOME/.config/${APP_SLUG}"
DATA_DIR="$HOME/.local/share/${APP_SLUG}"
# --------------------------------------------------

die() {
    echo "Error: $*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "required command '$1' not found"
}

get_desktop_dir() {
    local desktop_dir=""
    if command -v xdg-user-dir >/dev/null 2>&1; then
        desktop_dir="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    fi
    [ -n "$desktop_dir" ] || desktop_dir="$HOME/Desktop"
    printf '%s\n' "$desktop_dir"
}

ensure_safe_app_dir() {
    case "$APP_DIR" in
        "$HOME"/Applications/*) return 0 ;;
        *) die "refusing to install outside $HOME/Applications: $APP_DIR" ;;
    esac
}

maybe_switch_ubuntu_2210_to_old_releases() {
    local os_id="" os_codename="" reply="" backup=""

    [ -r /etc/os-release ] || return 0
    os_id="$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"' | head -n 1)"
    os_codename="$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release | tr -d '"' | head -n 1)"

    [ "$os_id" = "ubuntu" ] || return 0
    [ "$os_codename" = "kinetic" ] || return 0
    grep -Rqs 'old-releases.ubuntu.com/ubuntu' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null && return 0

    echo "Ubuntu 22.10 (kinetic) is EOL, so normal Ubuntu mirrors may fail."
    read -r -p "Switch /etc/apt/sources.list to old-releases.ubuntu.com now? [y/N] " reply || true
    case "$reply" in
        [Yy]|[Yy][Ee][Ss]) ;;
        *) echo "Skipping apt source change. apt may fail if sources are not already fixed."; return 0 ;;
    esac

    [ -f /etc/apt/sources.list ] || die "/etc/apt/sources.list was not found"
    backup="/etc/apt/sources.list.backup-${APP_SLUG}-$(date +%Y%m%d%H%M%S)"
    sudo cp /etc/apt/sources.list "$backup"
    sudo sed -Ei \
        's~https?://(([a-z]{2}\.)?archive|security)\.ubuntu\.com/ubuntu([/[:space:]]|$)~http://old-releases.ubuntu.com/ubuntu\3~g' \
        /etc/apt/sources.list
    echo "Backed up original apt sources to $backup"
}

install_dependencies() {
    echo "Installing build dependencies..."
    maybe_switch_ubuntu_2210_to_old_releases
    sudo apt update
    sudo apt install -y \
        build-essential cmake git gfortran make pkg-config autoconf automake libtool asciidoc \
        qtbase5-dev qtmultimedia5-dev libqt5serialport5-dev libqt5websockets5-dev qttools5-dev qttools5-dev-tools \
        libfftw3-dev libboost-all-dev libreadline-dev libusb-1.0-0-dev libudev-dev libasound2-dev \
        texinfo portaudio19-dev ca-certificates wget
}

detect_appimage_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo x86_64 ;;
        aarch64|arm64) echo aarch64 ;;
        *) die "unsupported CPU architecture: $(uname -m)" ;;
    esac
}

cleanup() {
    rm -rf "$BUILD_DIR"
    rmdir "$(dirname "$BUILD_DIR")" 2>/dev/null || true
}

detect_latest_release() {
    wget -qO "$BUILD_DIR/release.json" "$LATEST_RELEASE_API" || die "could not read the latest official release"
    python3 - "$BUILD_DIR/release.json" <<'PYTHON'
import json
import sys

with open(sys.argv[1]) as release_file:
    release = json.load(release_file)
if release["draft"] or release["prerelease"]:
    sys.exit("Expected the official general availability release")
print("Selected", release["tag_name"])
PYTHON
}

download_release_asset() {
    local suffix="$1" file="$2" asset="" url="" digest=""
    asset="$(python3 - "$BUILD_DIR/release.json" "$suffix" <<'PYTHON'
import json
import sys

with open(sys.argv[1]) as release_file:
    release = json.load(release_file)
assets = [a for a in release["assets"] if a["name"].startswith("wsjtx-") and a["name"].endswith(sys.argv[2])]
if len(assets) != 1:
    sys.exit("Expected one official release asset ending in " + sys.argv[2])
asset = assets[0]
print(asset["browser_download_url"], asset.get("digest") or "")
PYTHON
)"
    read -r url digest <<< "$asset"
    echo "Downloading ${url##*/}..."
    wget -O "$file" "$url"
    if [[ "$digest" == sha256:* ]]; then
        printf '%s  %s\n' "${digest#sha256:}" "$file" | sha256sum --check -
    fi
}

build_private_hamlib() {
    local source_dir="$1" version="" archive="$BUILD_DIR/hamlib.tar.gz"
    # Follow the Hamlib version pinned by this WSJT-X release.
    version="$(sed -nE 's/^[[:space:]]*hamlib_branch: "([0-9]+(\.[0-9]+)+)"[[:space:]]*$/\1/p' \
        "$source_dir/.github/workflows/release.yml" | sort -u)"
    [[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "could not identify the release's Hamlib version"
    echo "Building private Hamlib $version..."
    wget -O "$archive" "https://github.com/Hamlib/Hamlib/releases/download/$version/hamlib-$version.tar.gz"
    mkdir -p "$BUILD_DIR/hamlib-src"
    tar -xzf "$archive" -C "$BUILD_DIR/hamlib-src" --strip-components=1
    (
        cd "$BUILD_DIR/hamlib-src"
        ./configure --prefix="$BUILD_DIR/hamlib-prefix" --disable-shared --enable-static \
            --without-cxx-binding CFLAGS="-O2 -fPIC -fdata-sections -ffunction-sections"
        make -j"${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
        make install-strip
    )
}

build_and_stage_wsjtx() {
    local source_dir="$BUILD_DIR/source" build_tree="$BUILD_DIR/build" stage="$BUILD_DIR/stage"
    echo "Building the matching official source release for this system..."
    download_release_asset "-src.tar.gz" "$BUILD_DIR/source.tar.gz"
    install_dependencies
    mkdir -p "$source_dir"
    tar -xzf "$BUILD_DIR/source.tar.gz" -C "$source_dir" --strip-components=1
    build_private_hamlib "$source_dir"
    cmake -S "$source_dir" -B "$build_tree" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$APP_DIR" -DCMAKE_PREFIX_PATH="$BUILD_DIR/hamlib-prefix" \
        -DWSJT_RELEASE_CHANNEL=GA -DWSJT_GENERATE_DOCS=OFF -DWSJT_SKIP_MANPAGES=ON -DBUILD_TESTING=OFF
    cmake --build "$build_tree" --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
    DESTDIR="$stage" cmake --install "$build_tree"
    STAGED_APP_DIR="${stage}${APP_DIR}"
    [ -x "$STAGED_APP_DIR/bin/wsjtx" ] || die "staged WSJT-X executable was not found"
    [ -x "$STAGED_APP_DIR/bin/jt9" ] || die "staged jt9 decoder was not found"
    if [ -f "$STAGED_APP_DIR/share/pixmaps/wsjtx_icon.png" ]; then
        cp "$STAGED_APP_DIR/share/pixmaps/wsjtx_icon.png" "$STAGED_APP_DIR/wsjtx_icon.png"
    fi
}

download_and_stage_appimage() {
    local arch="$1" file="$STAGED_APP_DIR/wsjtx.AppImage"
    echo "Detecting latest official WSJT-X release for $arch..."
    detect_latest_release
    download_release_asset "-linux-${arch}.AppImage" "$file"
    chmod +x "$file"
    (cd "$BUILD_DIR" && "$file" --appimage-extract >/dev/null)
    [ -x "$BUILD_DIR/squashfs-root/AppRun" ] || die "AppImage entry point was not found"
    # Some upstream AppImages depend on a newer glibc or libstdc++ than ETC supplies.
    local app_root="$BUILD_DIR/squashfs-root" libraries="" binary=""
    for binary in wsjtx jt9; do
        [ -x "$app_root/usr/bin/$binary" ] || die "missing $binary in the AppImage"
        if ! libraries="$(ldd "$app_root/usr/bin/$binary" 2>&1)" ||
            [[ "$libraries" == *"not found"* ]]; then
            echo "The AppImage cannot load its libraries on this machine."
            build_and_stage_wsjtx
            return
        fi
    done
    if [ -f "$BUILD_DIR/squashfs-root/wsjtx_icon.png" ]; then
        cp -L "$BUILD_DIR/squashfs-root/wsjtx_icon.png" "$STAGED_APP_DIR/wsjtx_icon.png"
    fi
}

replace_app_dir() {
    local new_dir="$1"
    local backup_dir=""

    ensure_safe_app_dir
    [ -d "$new_dir" ] || die "staged app directory was not created: $new_dir"
    mkdir -p "$(dirname "$APP_DIR")"

    if [ -e "$APP_DIR" ]; then
        backup_dir="${APP_DIR}.previous.$$"
        rm -rf "$backup_dir"
        mv "$APP_DIR" "$backup_dir"
    fi

    if mv "$new_dir" "$APP_DIR"; then
        if [ -n "$backup_dir" ]; then
            rm -rf "$backup_dir"
        fi
    else
        if [ -n "$backup_dir" ]; then
            mv "$backup_dir" "$APP_DIR"
        fi
        die "could not replace $APP_DIR"
    fi
}

create_wrapper() {
    cat > "$STAGED_APP_DIR/run-${APP_SLUG}.sh" <<EOF
#!/bin/bash
set -e
export XDG_CONFIG_HOME="$CONFIG_DIR"
export XDG_DATA_HOME="$DATA_DIR"
mkdir -p "\$XDG_CONFIG_HOME" "\$XDG_DATA_HOME"
if [ -x "$APP_DIR/bin/wsjtx" ]; then
    exec "$APP_DIR/bin/wsjtx" --rig-name=Official "\$@"
fi
if [ ! -r /dev/fuse ] || [ ! -w /dev/fuse ]; then
    exec "$APP_DIR/wsjtx.AppImage" --appimage-extract-and-run --rig-name=Official "\$@"
fi
exec "$APP_DIR/wsjtx.AppImage" --rig-name=Official "\$@"
EOF
    chmod +x "$STAGED_APP_DIR/run-${APP_SLUG}.sh"
}

create_launcher() {
    local desktop_dir="$1"
    local desktop_file="$desktop_dir/${APP_SLUG}.desktop"

    local icon_path="$APP_DIR/wsjtx_icon.png"
    [ -f "$icon_path" ] || icon_path="applications-science"

    mkdir -p "$HOME/.local/share/applications" "$desktop_dir"

    cat > "$LOCAL_DESKTOP_FILE" <<EOF
[Desktop Entry]
Name=${DISPLAY_NAME}
Comment=Weak-signal digital modes
Exec="$WRAPPER_PATH"
Icon=${icon_path}
Terminal=false
Type=Application
Categories=AudioVideo;Audio;HamRadio;
StartupNotify=true
EOF

    cp "$LOCAL_DESKTOP_FILE" "$desktop_file"
    chmod +x "$LOCAL_DESKTOP_FILE" "$desktop_file"
    gio set "$desktop_file" metadata::trusted true >/dev/null 2>&1 || true
    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
}

echo "=== ${DISPLAY_NAME} Installer ==="

require_command wget
require_command flock
ensure_safe_app_dir
# Serialize installs and removals for this application only.
mkdir -p "$DATA_DIR"
exec 9<"$DATA_DIR"
flock -n 9 || die "another ${DISPLAY_NAME} installer or uninstaller is running"
mkdir -p "$BUILD_DIR"
BUILD_DIR="$(mktemp -d "$BUILD_DIR/run.XXXXXXXX")"
trap cleanup EXIT
require_command python3
require_command sha256sum
STAGED_APP_DIR="$BUILD_DIR/new-app"
mkdir -p "$STAGED_APP_DIR"
download_and_stage_appimage "$(detect_appimage_arch)"
create_wrapper
replace_app_dir "$STAGED_APP_DIR"
create_launcher "$(get_desktop_dir)"

echo "Done -> run ${DISPLAY_NAME}"
echo "Installed to: $APP_DIR"
echo "Configuration: $CONFIG_DIR"
echo "Data: $DATA_DIR"
