#!/usr/bin/env bash
#
# xone-xboxled-steamos.sh
# Reinstalls the xone driver (Xbox wireless dongle) on SteamOS.
#
# Usage:
#   ./xone-xboxled-steamos.sh                    installs the driver and firmware, then asks about the LED
#   ./xone-xboxled-steamos.sh 2                  installs and writes the LED rule with brightness 2, no prompt
#                                                (0 turns it off; controller default: 20)
#   ./xone-xboxled-steamos.sh --install-service  enables automatic reinstall on every boot
#   ./xone-xboxled-steamos.sh --remove-service   disables automatic reinstall
#   ./xone-xboxled-steamos.sh --auto             mode used by the service (no prompts)
#
# In manual mode, run as a regular user (no sudo). The script asks for the password when needed.

set -euo pipefail

SERVICE_NAME="xone-auto.service"
SERVICE_FILE="/etc/systemd/system/$SERVICE_NAME"
LED_RULE="/etc/udev/rules.d/99-xbox-led.rules"
XONE_REPO="https://github.com/dlundqvist/xone"

MODE="manual"
LED_VALUE=""
case "${1:-}" in
    --auto)            MODE="auto" ;;
    --install-service) MODE="install-service" ;;
    --remove-service)  MODE="remove-service" ;;
    "")                ;;
    *)                 LED_VALUE="$1" ;;
esac

# ---------- owner of the xone folder ----------
# When running as root (from the service), the folder belongs to user "deck", not /root.
if [[ $EUID -eq 0 ]]; then
    TARGET_USER="${XONE_USER:-deck}"
else
    TARGET_USER="$USER"
fi
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
XONE_DIR="$TARGET_HOME/xone"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_NAME="$(basename "$0")"
UNLOCKED=0

# ---------- messages ----------
# Colors only in a terminal; plain text in the log file.
if [[ -t 1 ]]; then
    C_BLUE=$'\033[1;34m'; C_GREEN=$'\033[1;32m'; C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_OFF=$'\033[0m'
else
    C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi
stamp() { [[ $MODE == auto ]] && printf '[%s] ' "$(date '+%F %T')" || true; }
info() { printf '\n'; stamp; printf '%s==> %s%s\n' "$C_BLUE" "$*" "$C_OFF"; }
ok()   { stamp; printf '%s  ✓ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
warn() { stamp; printf '%s  ! %s%s\n' "$C_YELLOW" "$*" "$C_OFF"; }
fail() { stamp; printf '%s  ✗ %s%s\n' "$C_RED" "$*" "$C_OFF" >&2; exit 1; }

# Runs a command as the folder owner (avoids git's "dubious ownership" error).
as_user() {
    if [[ $EUID -eq 0 && $TARGET_USER != root ]]; then
        sudo -u "$TARGET_USER" "$@"
    else
        "$@"
    fi
}

# ---------- re-lock the system on exit, even after an error ----------
relock() {
    if [[ $UNLOCKED -eq 1 ]]; then
        info "Re-locking the system"
        sudo steamos-readonly enable && ok "System locked."
    fi
}
trap relock EXIT

unlock() {
    if [[ $UNLOCKED -eq 0 ]]; then
        info "Unlocking the system"
        sudo steamos-readonly disable
        UNLOCKED=1
        ok "System unlocked."
    fi
}

# ---------- initial checks ----------
command -v steamos-readonly >/dev/null 2>&1 || fail "This script is for SteamOS (steamos-readonly not found)."

if [[ $MODE == manual && $EUID -eq 0 ]]; then
    fail "Run without sudo: ./$SCRIPT_NAME (the script asks for the password when needed)."
fi

if [[ -n "$LED_VALUE" && ! "$LED_VALUE" =~ ^[0-9]+$ ]]; then
    fail "Unknown option: '$LED_VALUE'. Use a number for the LED brightness, or --install-service / --remove-service."
fi

# ---------- enable or disable the automatic service ----------
if [[ $MODE == install-service ]]; then
    info "Installing the automatic reinstall service"
    unlock
    sudo tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=Reinstall the xone driver after SteamOS updates
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
Environment=XONE_USER=$TARGET_USER
ExecStart=$SCRIPT_PATH --auto
StandardOutput=append:$TARGET_HOME/xone-auto.log
StandardError=append:$TARGET_HOME/xone-auto.log
TimeoutStartSec=20min

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    sudo systemctl enable "$SERVICE_NAME"
    ok "Service enabled. On every boot it checks xone and reinstalls it if needed."
    ok "Log: $TARGET_HOME/xone-auto.log"
    warn "In automatic mode, Microsoft's terms of use notice for the firmware is accepted without asking."
    exit 0
fi

if [[ $MODE == remove-service ]]; then
    info "Removing the automatic reinstall service"
    unlock
    sudo systemctl disable "$SERVICE_NAME" 2>/dev/null || true
    sudo rm -f "$SERVICE_FILE"
    sudo systemctl daemon-reload
    ok "Service removed."
    exit 0
fi

KERNEL="$(uname -r)"
info "Current kernel: $KERNEL"

# ---------- already installed for this kernel? ----------
is_installed() {
    # No "grep -q" in pipes: it exits early, the writer gets SIGPIPE, and pipefail reports a false failure.
    dkms status 2>/dev/null | grep -F "$KERNEL" | grep '^xone/.*installed' >/dev/null
}

# Waits for internet access (it can take a while at boot). Up to ~3 minutes.
wait_network() {
    local tries=0
    until curl -sfI --max-time 5 https://github.com >/dev/null 2>&1; do
        tries=$((tries + 1))
        [[ $tries -ge 36 ]] && fail "No internet after 3 minutes. Run the script manually later."
        sleep 5
    done
    ok "Internet available."
}

# Finds the package of the running kernel (e.g. linux-neptune-72).
kernel_package() {
    local pkgbase="/usr/lib/modules/$KERNEL/pkgbase"
    if [[ -r "$pkgbase" ]]; then
        cat "$pkgbase"
        return
    fi
    local neptune
    neptune="$(grep -oE 'neptune-[0-9]+' <<<"$KERNEL" || true)"
    [[ -n "$neptune" ]] && echo "linux-$neptune"
}

install_xone() {
    if [[ $MODE == auto ]]; then
        info "Waiting for internet access"
        wait_network
    fi

    unlock

    info "Preparing pacman"
    sudo pacman-key --init
    sudo pacman-key --populate archlinux holo
    ok "Pacman keys ready."

    info "Installing kernel headers and build tools"
    local kernel_pkg
    kernel_pkg="$(kernel_package)"
    [[ -z "$kernel_pkg" ]] && fail "Could not find the package for kernel '$KERNEL'. Run 'pacman -Ss linux-neptune' and install the matching -headers package."
    echo "    Kernel package: $kernel_pkg"
    sudo pacman -S --needed --noconfirm "${kernel_pkg}-headers" base-devel dkms git
    ok "Headers and tools installed."

    info "Downloading or updating xone"
    if [[ -d "$XONE_DIR/.git" ]]; then
        as_user git -C "$XONE_DIR" pull --ff-only
    else
        as_user git clone "$XONE_REPO" "$XONE_DIR"
    fi
    ok "xone source in $XONE_DIR."

    info "Building and installing the driver"
    cd "$XONE_DIR"
    if ! sudo ./install.sh; then
        warn "Installation failed. Removing leftovers from a previous install and retrying."
        sudo ./uninstall.sh || true
        sudo ./install.sh || fail "xone installation failed. See the error above."
    fi
    is_installed || fail "DKMS does not show xone installed for kernel $KERNEL. Run 'dkms status' to check."
    ok "Driver built and installed."

    info "Installing the dongle firmware"
    local fw_args=()
    if [[ $MODE == auto ]]; then
        fw_args=(--skip-disclaimer)
    else
        echo "    Read Microsoft's terms of use notice and press Enter to accept."
    fi
    if [[ -x "$XONE_DIR/install/firmware.sh" ]]; then
        sudo "$XONE_DIR/install/firmware.sh" "${fw_args[@]}"
    elif command -v xone-get-firmware.sh >/dev/null 2>&1; then
        sudo xone-get-firmware.sh "${fw_args[@]}"
    else
        fail "Firmware script not found in $XONE_DIR/install/."
    fi
    ok "Firmware installed."
}

if is_installed; then
    ok "xone is already installed for this kernel. Nothing to reinstall."
else
    install_xone
fi

# ---------- load the driver ----------
info "Loading the driver"
sudo modprobe xone_dongle
grep -q '^xone_dongle ' /proc/modules || fail "The xone_dongle module did not load. Check: sudo dmesg | grep -i xone"
ok "Driver loaded."

# ---------- LED rule (manual mode only) ----------
LED_DEFAULT=2

# Maximum brightness: read from the controller if connected; otherwise 50.
led_max() {
    local f
    f="$(compgen -G '/sys/class/leds/gip*/max_brightness' | head -n1 || true)"
    if [[ -n "$f" && -r "$f" ]]; then cat "$f"; else echo 50; fi
}

# Brightness stored in the current rule (empty if there is no rule).
led_current() {
    [[ -f "$LED_RULE" ]] || return 0
    grep -oE 'brightness\}="[0-9]+"' "$LED_RULE" | grep -oE '[0-9]+' || true
}

# Writes the rule and applies it right away to the connected controller.
write_led_rule() {
    local value="$1" led
    info "Writing the LED rule (brightness $value)"
    unlock
    echo "ACTION==\"add\", SUBSYSTEM==\"leds\", KERNEL==\"gip*\", ATTR{brightness}=\"$value\"" \
        | sudo tee "$LED_RULE" >/dev/null
    sudo udevadm control --reload
    ok "Rule written to $LED_RULE."
    for led in /sys/class/leds/gip*; do
        [[ -e "$led/brightness" ]] || continue
        echo "$value" | sudo tee "$led/brightness" >/dev/null
        ok "Brightness applied to the connected controller."
    done
}

# Asks whether to set up the LED and which value to use.
ask_led() {
    local current max answer value
    current="$(led_current)"
    max="$(led_max)"

    echo
    if [[ -n "$current" ]]; then
        read -rp "Current LED brightness: $current. Change it? [y/N] " answer || true
    else
        read -rp "Set the brightness of the Xbox button LED? [y/N] " answer || true
    fi
    [[ "$answer" =~ ^[sSyY] ]] || { ok "LED left unchanged."; return 0; }

    while true; do
        read -rp "Brightness (0 turns it off, 20 is the default, max $max) [$LED_DEFAULT]: " value || true
        value="${value:-$LED_DEFAULT}"
        if [[ "$value" =~ ^[0-9]+$ ]] && (( value <= max )); then
            break
        fi
        warn "Invalid value. Enter a number from 0 to $max."
    done
    write_led_rule "$value"
}

if [[ $MODE == manual ]]; then
    if [[ -n "$LED_VALUE" ]]; then
        (( LED_VALUE <= $(led_max) )) || fail "Brightness $LED_VALUE is above the maximum ($(led_max))."
        write_led_rule "$LED_VALUE"
    elif [[ -t 0 ]]; then
        ask_led
    elif [[ -n "$(led_current)" ]]; then
        ok "LED rule already exists (brightness $(led_current))."
    else
        warn "No LED rule. To create one: ./$SCRIPT_NAME <brightness>"
    fi

    info "Summary"
    dkms status | grep '^xone/' || true
    sudo dmesg | grep -i xone | tail -5 || true
    printf '\n%sDone! Unplug and replug the dongle, then pair the controller.%s\n' "$C_GREEN" "$C_OFF"
fi
