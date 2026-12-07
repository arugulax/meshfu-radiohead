# MeshFu RadioHead

A Raspberry Pi image that holds your LoRa radios where the antennas are: in the attic, on the mast,
in the vehicle. [MeshFu](https://meshfu.com/) runs on a machine somewhere else and reaches the radios
over the network.

Version 0.5, **experimental**. It has run on a Raspberry Pi 4 with two USB LoRa sticks, used by its
makers only.

## What it does

- Runs each USB LoRa stick (MeshStick 1262 and other CH341-based SX1262 sticks) as one of:
  - a **Meshtastic** node (meshtasticd), on TCP port 4403 upward;
  - a **MeshCore** node with one companion port (openHop), on TCP port 5000 upward;
  - a **Reticulum** LoRa interface (LoRaHAM daemon and rnsd), on TCP port 4242 upward.
- Optional, off by default: an **ADS-B** receiver on an RTL-SDR dongle (receive only).
- **Go dark**: one command stops every transmitter and keeps it stopped across restarts.
- **Read-only system**, logs in memory, a hardware watchdog; radio keys and settings live on a
  small separate data partition.
- **SSH by key only**, no default passwords. The firewall drops everything except SSH and the
  radio ports, and those answer only the addresses you allow.
- No automatic updates, no calls to outside servers, no internet time.

## Set up a box

1. Write `radiohead-<version>.img.xz` to an SD card (8 GB or larger), with Raspberry Pi Imager
   ("Use custom", and **no** OS customisation) or:

       xz -dc radiohead-<version>.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress

2. On the card's small first partition (it shows up as a normal drive):
   - **Required:** a file named `authorized_keys` with your SSH public key(s), one per line.
   - Optional: copy `radiohead.conf.example` to `radiohead.conf` and fill in what you need:
     Wi-Fi network and key, your MeshFu server's address, who may reach the box, a time server,
     host name and time zone. Every setting is explained in the file.
3. Put the card in the Pi, connect Ethernet if you can, and power on. The first start configures
   the box and restarts once into the read-only system (about 2 minutes). If something is wrong
   (for example no SSH key), the box stays up unsealed and writes the reason to
   `radiohead-firstboot-error.txt` on that partition: fix it and restart.
4. Log in: `ssh radiohead@radiohead.local` (on Ethernet) or `ssh radiohead@<address>`.

Without a Wi-Fi setting the box uses Ethernet only: DHCP first, and a link-local address
(169.254.x.x) on a direct cable to a laptop.

Without a MeshFu server address, the radio ports answer the same addresses as SSH: by default the
private address ranges (10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16), never the
public internet. Set `SERVER_ADDR` to open them to your MeshFu server only.

## On the box

| Command | What it does |
|---|---|
| `radiohead list` | every stick seen or assigned, its role, state and port |
| `sudo radiohead assign <serial> meshtastic\|meshcore\|reticulum\|none` | give a stick a role |
| `sudo radiohead set <serial> <key> <value>` | a MeshCore name or radio value |
| `sudo radiohead-dark on` / `off` / `status` | stop or restart every transmitter |
| `sudo radiohead-wifi-key set <network>` | save or replace the Wi-Fi key (read from standard input) |
| `sudo radiohead-adsb on` / `off` / `status` | the ADS-B receiver |
| `sudo radiohead-status` | image version, power, temperature, network, failed units |
| `sudo radiohead-maint off` / `on`, then restart | turn the read-only system off to make lasting changes, or back on |

Then add each radio in MeshFu as a network radio, at the box's address and the stick's port.

**Before a radio transmits**, set its region and power for where you are and for the antenna you
use. A Meshtastic node with no region does not transmit; a MeshCore node starts on the US preset and
sends an advert every hour (change with `radiohead set`). The tools refuse MeshCore frequencies
outside 902-928 MHz. Using the amateur bands needs a license.

## Build the image

On Linux (x86-64 with qemu-user and binfmt, or arm64), as root, with the network for the base
image and packages:

    sudo image/release.sh

It builds `build/radiohead.img` from the pinned Raspberry Pi OS Lite image, runs the image checks
(`tests/check_image.sh`) and the first-boot trial (`tests/firstboot_trial.sh`), and only then writes
`build/radiohead-<version>.img.xz` with its checksum. The pinned versions are in
`image/config/build.env`.

## License

RadioHead's own scripts and configuration: GPL-3.0-only (`LICENSE`). The programs the image
carries keep their own licenses: see `NOTICE.md` and `LICENSES/`.

Meshtastic® is a registered trademark of Meshtastic LLC. MeshFu RadioHead is not affiliated with
Meshtastic LLC, the MeshCore or openHop projects, the LoRaHAM project, Reticulum, or Raspberry Pi Ltd.
