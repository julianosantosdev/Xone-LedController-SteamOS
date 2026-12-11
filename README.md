# Xone-XboxLed-SteamOS Script

Keep the **Xbox Wireless Adapter** (dongle) working on **SteamOS**, even after system updates.

SteamOS does not ship a driver for the Xbox wireless dongle, and every SteamOS update replaces the system image, which wipes any driver you installed by hand. This script installs the [xone](https://github.com/dlundqvist/xone) driver and its firmware in one command, and can reinstall it automatically on boot after each update.

**Built and tested setup:**
  - Desktop PC running SteamOS 3.9
  - Ryzen 7 5700X
  - Radeon RX 9070 XT
  - Linux 7.2
  - Microsoft Xbox Wireless Adapter 2nd Generation (model 1790)
  - December 11 2026

## Features

- **One command** to install the driver, firmware and build tools.
- **Automatic reinstall after updates** through an optional systemd service.
- **Safe to run again:** if xone is already installed for the current kernel, it only loads the driver.
- **Always re-locks the system** (`steamos-readonly enable`), even if something fails midway.
- **Xbox button LED brightness:** set it once and it is applied every time the controller connects.
- **Clear output** that says which step failed, plus a log file for the automatic mode.

## Requirements

- SteamOS 3.x on a device or PC with a USB port for the dongle.
- Internet connection.
- A password for the `deck` user, because `sudo` needs one. Set it in Desktop Mode with `passwd`.
- A wired controller or keyboard while you set things up.

## Installation

In Desktop Mode, open Konsole and run:

```bash
cd ~
curl -LO https://raw.githubusercontent.com/julianosantosdev/Xone-LedController-SteamOS/main/xone-xboxled-steamos.sh
chmod +x xone-xboxled-steamos.sh
./xone-xboxled-steamos.sh
```

Keep the script in your home folder. Your home folder survives SteamOS updates; system folders such as `/usr/local/bin` do not.

When the script finishes, unplug and replug the dongle and pair the controller.

## Usage

| Command | What it does |
| --- | --- |
| `./xone-xboxled-steamos.sh` | Installs the driver and firmware, then asks whether to set the LED brightness |
| `./xone-xboxled-steamos.sh 2` | Installs and sets the LED brightness to 2, without asking |
| `./xone-xboxled-steamos.sh --install-service` | Enables the automatic reinstall on every boot |
| `./xone-xboxled-steamos.sh --remove-service` | Disables the automatic reinstall |
| `./xone-xboxled-steamos.sh --auto` | Mode used by the service (no prompts); you normally don't run it yourself |

### LED brightness

Brightness goes from `0` (off) to the controller's maximum (usually `50`). The default is `20`. The script writes a udev rule to `/etc/udev/rules.d/99-xbox-led.rules`, which survives updates, and applies the value to the connected controller right away.

### Automatic reinstall after updates

```bash
./xone-xboxled-steamos.sh --install-service
```

On every boot, the service checks whether xone is installed for the running kernel:

- **Installed:** it loads the driver and exits in a few seconds.
- **Missing (after an update):** it waits for the internet, reinstalls everything and loads the driver. The dongle starts working one or two minutes after boot.

Output goes to `~/xone-auto.log`.

The service runs the script from where it was when you enabled it. If you move or rename the script, run `--install-service` again from the new location. Don't delete the script while the service is enabled.

Once the service is enabled, you can remove the `deck` password if you prefer (`sudo passwd -d deck`). The service runs as root and does not need it.

## How it works

1. Unlocks the read-only system (`steamos-readonly disable`).
2. Initializes the pacman keyring.
3. Installs the kernel headers that match the running kernel, plus `base-devel`, `dkms` and `git`.
4. Clones or updates xone in `~/xone`.
5. Builds and installs the driver with DKMS.
6. Downloads the dongle firmware from Microsoft through xone's own script.
7. Loads the `xone_dongle` module.
8. Re-locks the system.

### What survives a SteamOS update

| Survives | Wiped |
| --- | --- |
| `~/xone` (source code) | The compiled driver |
| `~/xone-xboxled-steamos.sh` | Packages installed with pacman |
| The LED rule in `/etc` | The downloaded firmware |
| The systemd service in `/etc` | |

## Uninstall

```bash
./xone-xboxled-steamos.sh --remove-service
cd ~/xone && sudo ./uninstall.sh
sudo rm /etc/udev/rules.d/99-xbox-led.rules
rm ~/xone-xboxled-steamos.sh ~/xone-auto.log
rm -rf ~/xone
```

Run `sudo steamos-readonly disable` before the uninstall and `sudo steamos-readonly enable` after it. The next SteamOS update also clears the driver.

## Troubleshooting

| Problem | What to do |
| --- | --- |
| `sudo` asks for a password you never set | Run `passwd` to create one |
| `target not found` when installing headers | Run `pacman -Ss linux-neptune` and install the `-headers` package that matches `uname -r` |
| Driver loads but the dongle doesn't turn on | The firmware is missing: run the script again and accept the Microsoft notice |
| Controller doesn't pair | Unplug and replug the dongle, then pair again |
| The automatic mode failed | Check `~/xone-auto.log` |

To see the driver's messages:

```bash
sudo dmesg | grep -i xone
```

## Known limitations

- **Future kernels:** xone is an out-of-tree driver. Its README says support for kernels newer than 7.2 is not guaranteed. SteamOS 3.10 moves to Linux 7.3, so the build may fail there until xone catches up. If that happens, the script stops with an error and your system is left locked and unchanged. A USB Bluetooth adapter works with Xbox controllers without any extra driver.
- **Not official:** Valve doesn't support changes to the read-only system. Use at your own risk.

## Legal

- This project is not affiliated with Valve or Microsoft. "Xbox" and "SteamOS" are trademarks of their owners and are used here only to describe compatibility.
- This repository does **not** contain or redistribute Microsoft's firmware. The firmware is downloaded from Microsoft's servers on your machine by xone's own script.
- In manual mode, you read and accept Microsoft's terms notice yourself. In automatic mode (`--auto`, used by the service), the notice is accepted without asking. By enabling the service, you accept those terms.

## Credits

- [dlundqvist/xone](https://github.com/dlundqvist/xone), the maintained xone fork this script installs.
- [medusalix/xone](https://github.com/medusalix/xone), the original xone project.

## License

[MIT](LICENSE)
