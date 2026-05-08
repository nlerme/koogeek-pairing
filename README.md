# koogeek-pairing

`koogeek-pairing` is an interactive Linux helper for pairing Koogeek HomeKit Wi-Fi accessories without an iPhone, iPad, or other Apple device.

**Scope:** tested only with **Koogeek O1EU**. It may work with other Koogeek HomeKit Wi-Fi accessories that expose an Apple WAC setup access point, but they are untested.

**Tested on:** Linux with NetworkManager.

## What it does

The script guides you through the complete pairing flow:

1. checks the required Linux tools;
2. optionally installs missing dependencies after explicit confirmation;
3. automatically clones `BertoldVdb/WACResearch`;
4. builds a small local WAC client wrapper;
5. scans open Wi-Fi access points and lets you select the temporary Koogeek/HomeKit setup network by number;
6. connects your computer to the accessory setup access point;
7. discovers the WAC service with mDNS/Avahi;
8. scans visible Wi-Fi networks and lets you select the target home network by number;
9. sends the selected SSID and password to the accessory through WAC.

## Important warnings

This tool changes the network state of the local machine. It may temporarily disconnect Ethernet, WWAN, VPN, or other non-Wi-Fi interfaces unless you run it with `--keep-network`.

Do **not** run it through SSH unless you know exactly what you are doing.

The target Wi-Fi network should usually be:

- 2.4 GHz, or a combined 2.4/5 GHz SSID known to work with IoT devices;
- WPA2-Personal;
- not WPA3-only;
- not an isolated guest network.

## Security note about the Wi-Fi password

The script does not print the target Wi-Fi password.

The bundled local WAC client wrapper reads the password from standard input. This avoids exposing the password as a process command-line argument, which would otherwise be visible to local process inspection tools such as `ps`.

## Requirements

Required commands:

- `bash`
- `nmcli` / NetworkManager
- `avahi-browse` / Avahi
- `git`
- `go`
- `python3`
- `ip`
- `timeout`

On Debian/Ubuntu-like systems, the corresponding packages are typically:

```bash
sudo apt-get install network-manager avahi-utils git golang-go python3 iproute2 coreutils
```

The script can offer to install missing dependencies automatically, but it asks before doing so.

## Usage

```bash
chmod +x pair-koogeek.sh
./pair-koogeek.sh
```

Show help:

```bash
./pair-koogeek.sh --help
```

Keep non-Wi-Fi interfaces connected:

```bash
./pair-koogeek.sh --keep-network
```

Disable dependency installation prompts:

```bash
./pair-koogeek.sh --no-install
```

Use a custom WACResearch checkout directory:

```bash
./pair-koogeek.sh --wac-dir "$HOME/.cache/koogeek-pairing/WACResearch"
```

Use a specific WACResearch branch, tag, or commit:

```bash
./pair-koogeek.sh --wac-ref master
```

## Koogeek O1EU setup mode

For the tested Koogeek O1EU power strip:

1. plug in the power strip;
2. hold the button of outlet #1 for about 10 seconds;
3. release it when the green LED starts blinking slowly;
4. wait a few seconds for the temporary open Wi-Fi setup access point to appear.

## Home Assistant

After the accessory joins your Wi-Fi network, it should advertise itself as a HomeKit accessory.

You can check this with:

```bash
avahi-browse -rt _hap._tcp
```

Then add it in Home Assistant through:

```text
Settings → Devices & services → HomeKit Device
```

Use the HomeKit code printed on the accessory.

## Troubleshooting

### The temporary Koogeek/HomeKit access point is not listed

- Reset the accessory again.
- Wait 10–20 seconds after the LED starts blinking.
- Move the computer closer to the accessory.
- Make sure your Wi-Fi adapter is managed by NetworkManager.

### WAC discovery fails

The script first tries mDNS/Avahi discovery for `_mfi-config._tcp`. If that fails, it falls back to the Wi-Fi gateway address for the setup network.

You can manually inspect discovery with:

```bash
avahi-browse -rt _mfi-config._tcp
```

### Configuration succeeds but the accessory does not appear on the network

- Check that the selected SSID is 2.4 GHz compatible.
- Avoid WPA3-only mode.
- Avoid isolated guest networks.
- Verify that the Wi-Fi password was typed correctly.
- Reset the accessory and retry.

## Third-party dependency

This project automatically clones and builds against [`BertoldVdb/WACResearch`](https://github.com/BertoldVdb/WACResearch), an MIT-licensed implementation of Apple Wireless Accessory Configuration research code.

WACResearch is not vendored in this repository.

## License

Copyright (C) 2026 Nicolas Lermé

This project is licensed under the GNU Lesser General Public License version 3 only. See [`LICENSE`](LICENSE).
