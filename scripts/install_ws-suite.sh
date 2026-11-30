#!/bin/bash
set -euo pipefail

# Author: Eric Rouse (VA3FYB)

# --- EDIT THESE if adapting for another program ---
PROGRAM_NAME="ws-suite"
APP_SLUG="${PROGRAM_NAME}"
DISPLAY_NAME="WS - Digital Mode Suite"
FILES_URL="https://sourceforge.net/projects/wsjt-x-improved/files/"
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
        texinfo patch portaudio19-dev ca-certificates wget
}

cleanup() {
    rm -rf "$BUILD_DIR"
    rmdir "$(dirname "$BUILD_DIR")" 2>/dev/null || true
}

detect_latest_release() {
    local page="" folder="" version="" source_page="" source_file=""
    echo "Detecting latest WS Suite standard Qt5 source release..."
    page="$(wget -qO- "$FILES_URL")" || die "could not read the SourceForge project listing"
    folder="$(printf '%s\n' "$page" | grep -oE 'title="WS_v[0-9]+(\.[0-9]+)+"' | cut -d'"' -f2 | sort -Vu | tail -n 1 || true)"
    [ -n "$folder" ] || die "no WS Suite release folder found"
    version="${folder#WS_v}"
    source_page="$(wget -qO- "${FILES_URL}${folder}/Source%20code/")" || die "could not read the source listing for $folder"
    source_file="$(printf '%s\n' "$source_page" | grep -oE 'ws-[0-9.]+_[0-9]+\.tgz' \
        | awk -v name="ws-${version}" -F_ '$1 == name' | sort -Vu | tail -n 1 || true)"
    [ -n "$source_file" ] || die "no standard Qt5 source archive found for $folder"
    SOURCE_FILE="$source_file"
    SOURCE_URL="https://downloads.sourceforge.net/project/wsjt-x-improved/${folder}/Source%20code/${source_file}"
    echo "Selected $SOURCE_FILE"
}

build_and_stage_ws() {
    local source_dir="$BUILD_DIR/source"
    local build_tree="$BUILD_DIR/build"
    local stage="$BUILD_DIR/stage"
    local jobs="${CMAKE_BUILD_PARALLEL_LEVEL:-2}"

    mkdir -p "$source_dir"
    echo "Downloading $SOURCE_FILE..."
    wget -O "$BUILD_DIR/$SOURCE_FILE" "$SOURCE_URL"
    tar -xzf "$BUILD_DIR/$SOURCE_FILE" -C "$source_dir" --strip-components=1

    # The outer CMake project builds its bundled Hamlib privately. Stop at
    # the build target, then stage the inner install under a temporary root.
    cmake -S "$source_dir" -B "$build_tree" -G "Unix Makefiles" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$APP_DIR" \
        -DWSJT_GENERATE_DOCS=OFF -DWSJT_SKIP_MANPAGES=ON -DBUILD_TESTING=OFF
    cmake --build "$build_tree" --target wsjtx-build --parallel "$jobs"
    DESTDIR="$stage" cmake --install "$build_tree/wsjtx-prefix/src/wsjtx-build"
    STAGED_APP_DIR="${stage}${APP_DIR}"
    [ -x "$STAGED_APP_DIR/bin/ws" ] || die "staged WS executable was not found"
    [ -x "$STAGED_APP_DIR/bin/jt9" ] || die "staged jt9 decoder was not found"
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
export LD_LIBRARY_PATH="$APP_DIR/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
mkdir -p "\$XDG_CONFIG_HOME" "\$XDG_DATA_HOME"
exec "$APP_DIR/bin/ws" "\$@"
EOF
    chmod +x "$STAGED_APP_DIR/run-${APP_SLUG}.sh"
}

create_launcher() {
    local desktop_dir="$1"
    local desktop_file="$desktop_dir/${APP_SLUG}.desktop"

    local icon_path="$APP_DIR/share/pixmaps/ws_icon.png"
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
detect_latest_release
install_dependencies
build_and_stage_ws
create_wrapper
replace_app_dir "$STAGED_APP_DIR"
create_launcher "$(get_desktop_dir)"

echo "Done -> run ${DISPLAY_NAME}"
echo "Installed to: $APP_DIR"
echo "Configuration: $CONFIG_DIR"
echo "Data: $DATA_DIR"
