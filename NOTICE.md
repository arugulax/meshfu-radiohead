# Third-party software in MeshFu RadioHead

RadioHead's own scripts and configuration are licensed under the GNU General Public License,
version 3 only (`LICENSE`). The image also carries the programs below, each under its own license.
The license texts are in `LICENSES/`, and the built image keeps a copy in
`/usr/share/doc/radiohead/`.

| Program | Version | License | Upstream | In this repository |
|---|---|---|---|---|
| Raspberry Pi OS Lite (base image) | 2026-12-03, arm64 | Debian packages, each under its own license (see `/usr/share/doc/*/copyright` in the image) | downloads.raspberrypi.com | downloaded and checked against a pinned hash at build time |
| meshtasticd | 2.7.26 | GPL-3.0 | github.com/meshtastic/firmware | downloaded from the Meshtastic package repository at build time, checked against a pinned hash |
| openHop Repeater | 1.1.4 | MIT (`LICENSES/MIT-openHop-repeater.txt`) | github.com/openhop-dev/openhop_repeater | source: `vendor/openhop-repeater-1.1.4-src.tar.gz`; built environment: `vendor/openhop-venv-1.1.4-py313-arm64.tar.gz` |
| openhop_core | 1.1.3 | MIT (`LICENSES/MIT-openhop_core.txt`) | github.com/openhop-dev/openhop_core | inside the openHop environment |
| LoRaHAM daemon | 1.7.3 (5da6ab7) | GPL-3.0 (`LICENSES/GPL-3.0.txt`) | github.com/makrohard/LoRaHAM_Daemon | source: `vendor/loraham-daemon-5da6ab7-git.tar.gz`; built: `vendor/loraham-daemon-1.7.3-arm64.tar.gz` |
| RadioLib | 72be77d | MIT (`LICENSES/MIT-RadioLib.txt`) | github.com/jgromes/RadioLib | source: `vendor/radiolib-72be77daf.tar.gz` (built into the LoRaHAM daemon) |
| libch341-spi-userspace | 745bd06 | GPL-2.0-or-later (`LICENSES/GPL-2.0.txt`) | github.com/makrohard/libch341-spi-userspace | source: `vendor/libch341-745bd06-git.tar.gz` (built into the LoRaHAM daemon) |
| LoRaHAM Reticulum interface (loraham-rns-interface) | 0.4.2, with the local changes in `vendor/loraham-rns/local.patch` | MIT (`LICENSES/MIT-loraham-rns-interface.txt`) | the LoRaHAM project (makrohard) | `vendor/loraham-rns/` |
| Reticulum (RNS) | 1.6.1 | Reticulum License (`LICENSES/Reticulum-License.txt`) | github.com/markqvist/Reticulum | built environment: `vendor/reticulum-venv-1.6.1-py313-arm64.tar.gz` |

The Python environments also contain the libraries those programs depend on; each library's own
license file is inside the environment, beside the library (`*.dist-info/`).

The Reticulum License allows use and redistribution with conditions of its own, among them that
the software is not used in systems designed to harm people, and not used to train AI or machine
learning systems. Read it before you redistribute the image.

The source of every GPL program that is built here is in `vendor/`, at the version that was built.
