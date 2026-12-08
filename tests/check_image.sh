#!/bin/bash
# Static checks on a built image, mounted read-only. No part of the image is executed.
#   sudo tests/check_image.sh build/radiohead.img
set -u
IMG=${1:?image file}
PATH=$PATH:/usr/sbin:/sbin
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
M=$(mktemp -d /var/tmp/radiohead-chk.XXXXXX)
L=$(losetup -fP --show -r "$IMG")
trap 'umount "$M/boot/firmware" "$M/data" "$M" 2>/dev/null; losetup -d "$L" 2>/dev/null; rmdir "$M" 2>/dev/null' EXIT
mount -o ro,noload "${L}p2" "$M" && mount -o ro "${L}p1" "$M/boot/firmware" && mount -o ro,noload "${L}p3" "$M/data" || { echo "FAIL could not mount the image"; exit 1; }
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok    $*"; }
bad() { fail=$((fail+1)); echo "FAIL  $*"; }
chk() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
not() { ! "$@"; }
enabled() { find "$M/etc/systemd/system" -name "$1" -type l 2>/dev/null | grep -q . && [ "$(readlink "$M/etc/systemd/system/$1")" != /dev/null ]; }
masked()  { [ "$(readlink "$M/etc/systemd/system/$1" 2>/dev/null)" = /dev/null ]; }
shadow()  { awk -F: -v u="$1" '$1==u{print $2}' "$M/etc/shadow"; }
CMD=$M/boot/firmware/cmdline.txt

echo "== mesh roles"
chk "meshtasticd is installed at the pinned version" sh -c "grep -A8 '^Package: meshtasticd\$' '$M/var/lib/dpkg/status' | grep -q '^Version: 2.7.26.61'"
chk "meshtasticd program present"            test -x "$M/usr/bin/meshtasticd"
chk "packaged meshtasticd unit is masked"    masked meshtasticd.service
chk "per-stick Meshtastic unit present, not enabled" sh -c "test -f '$M/etc/systemd/system/radiohead-meshtastic@.service' && ! find '$M/etc/systemd/system' -name 'radiohead-meshtastic@*' -type l | grep -q ."
chk "per-stick MeshCore unit present, not enabled" sh -c "test -f '$M/etc/systemd/system/radiohead-meshcore@.service' && ! find '$M/etc/systemd/system' -name 'radiohead-meshcore@*' -type l | grep -q ."
chk "both mesh units belong to the transmit target and honour the dark flag" sh -c "for u in meshtastic meshcore; do grep -qx 'PartOf=radiohead-tx.target' '$M/etc/systemd/system/radiohead-'\$u'@.service' && grep -qx 'ConditionPathExists=!/data/radiohead/dark' '$M/etc/systemd/system/radiohead-'\$u'@.service' || exit 1; done"
chk "openHop environment present"            test -x "$M/opt/radiohead/openhop/venv/bin/python"
chk "openHop repeater code present"          sh -c "ls -d $M/opt/radiohead/openhop/venv/lib/python3*/site-packages/repeater >/dev/null"
chk "LoRaHAM daemon present"                 test -x "$M/opt/radiohead/loraham/bin/loraham_daemon"
chk "LoRaHAM stick library present"          test -f "$M/opt/radiohead/loraham/bin/lib/libloraham-ch341.so"
chk "Reticulum environment present"          test -x "$M/opt/radiohead/reticulum/venv/bin/rnsd"
chk "Reticulum interface for the daemon has the 915 MHz rows" grep -q '"915": (902_000_000, 928_000_000, 14)' "$M/opt/radiohead/loraham/py/loraham_rns/interface.py"
chk "Reticulum units present, not enabled"   sh -c "test -f '$M/etc/systemd/system/radiohead-reticulum@.service' && test -f '$M/etc/systemd/system/radiohead-loraham@.service' && ! find '$M/etc/systemd/system' \\( -name 'radiohead-reticulum@*' -o -name 'radiohead-loraham@*' \\) -type l | grep -q ."
chk "Reticulum units belong to the transmit target and honour the dark flag" sh -c "for u in reticulum loraham; do grep -q '^PartOf=radiohead-tx.target' '$M/etc/systemd/system/radiohead-'\$u'@.service' && grep -qx 'ConditionPathExists=!/data/radiohead/dark' '$M/etc/systemd/system/radiohead-'\$u'@.service' || exit 1; done"
chk "nothing under /opt/radiohead is writable by the radio account" sh -c "! find '$M/opt/radiohead' ! -user 0 | grep -q ."
chk "radio accounts exist"                   sh -c "grep -q '^rhradio:' '$M/etc/passwd' && grep -q '^meshtasticd:' '$M/etc/passwd'"
chk "radiohead tool present and runnable"    test -x "$M/usr/local/sbin/radiohead"
chk "tools answer by plain name"             sh -c "for t in radiohead radiohead-dark radiohead-wifi-key radiohead-hwaddr; do test -L '$M/usr/local/bin/'\$t || exit 1; done"
chk "MeshCore names default to RadioHead"    grep -q '"repeater_name": "RadioHead"' "$M/usr/local/lib/radiohead/meshcore_config.py"
chk "MeshCore config refuses frequencies outside 902-928 MHz" grep -q 'US_BAND = (902000000, 928000000)' "$M/usr/local/lib/radiohead/meshcore_config.py"
chk "mesh ports: for the MeshFu server when one is set, else the management set" sh -c "grep -q 'ip saddr @server4 tcp dport @mesh_tcp accept' $M/etc/nftables.conf && grep -q 'ip saddr @mgmt4 tcp dport @mesh_tcp_mgmt accept' $M/etc/nftables.conf"
chk "no mesh port is open before a stick is assigned" sh -c "grep -q 'set mesh_tcp { type inet_service; }' $M/etc/nftables.conf && grep -q 'set mesh_tcp_mgmt { type inet_service; }' $M/etc/nftables.conf"
chk "no stick assignment ships in the image" not test -e "$M/data/radiohead/radios.json"
chk "go-dark never stops mounts"             grep -qF '/^radiohead-.*\.service$/' "$M/usr/local/sbin/radiohead-dark"
chk "start-up turns Wi-Fi on unless go-dark turned it off" grep -q 'nmcli radio wifi on' "$M/usr/local/sbin/radiohead-dark"

echo "== layout"
chk "three partitions"                       test -b "${L}p3"
chk "data partition is ext4, labelled rhdata" sh -c "blkid -o value -s LABEL ${L}p3 | grep -qx rhdata"
chk "fstab mounts the boot partition read-only" grep -Eq '/boot/firmware[[:space:]]+vfat[[:space:]]+ro' "$M/etc/fstab"
chk "fstab mounts /data, and a missing card partition cannot block boot" grep -Eq '/data[[:space:]]+ext4.*nofail' "$M/etc/fstab"
chk "fstab PARTUUIDs match the image" sh -c "id=\$(sfdisk -d $IMG | awk -F0x '/label-id/{print \$2}'); [ \$(grep -c \"PARTUUID=\$id-0\" $M/etc/fstab) = 3 ] && grep -q \"root=PARTUUID=\$id-02\" $CMD"

echo "== first boot"
chk "stock first-boot removed (cloud-init)"  not test -e "$M/usr/bin/cloud-init"
chk "no cloud-init seed files on the boot partition" not ls "$M/boot/firmware/user-data" "$M/boot/firmware/network-config"
chk "kernel command line: no auto-resize, no init override" not grep -Eq ' resize| init=' "$CMD"
chk "read-only overlay is off until first boot finishes" not grep -q 'overlayroot=' "$CMD"
chk "overlay hook is in the initramfs package set" test -e "$M/usr/share/initramfs-tools/scripts/init-bottom/overlayroot"
chk "our first-boot unit is enabled"          enabled 'radiohead-firstboot.service'
chk "first boot not yet marked done"          not test -e "$M/etc/radiohead/firstboot.done"
chk "example config is on the boot partition" test -s "$M/boot/firmware/radiohead.conf.example"

echo "== identity is not baked in"
chk "no SSH host keys in the image"           not ls "$M"/etc/ssh/ssh_host_*
chk "machine-id is empty"                     not test -s "$M/etc/machine-id"
chk "no saved Wi-Fi connection or key anywhere" not grep -rlE 'type=wifi|psk=' "$M/etc/NetworkManager/system-connections" "$M/etc/radiohead" "$M/data"

echo "== logins"
chk "admin user exists with uid 1000"         grep -q '^radiohead:x:1000:' "$M/etc/passwd"
chk "stock 'pi' user is gone"                 not grep -q '^pi:' "$M/etc/passwd"
chk "admin password is locked"                sh -c "case \"$(shadow radiohead)\" in '!'*|'*'*) exit 0;; *) exit 1;; esac"
chk "root password is locked"                 sh -c "case \"$(shadow root)\" in '!'*|'*'*) exit 0;; *) exit 1;; esac"
chk "no account has an empty password"        not awk -F: '$2==""{f=1} END{exit !f}' "$M/etc/shadow"
chk "only root and the admin have a usable password field or shell login" sh -c "[ \$(awk -F: '\$7 !~ /nologin|false|sync|shutdown|halt/ {print \$1}' $M/etc/passwd | sort | tr '\n' ' ' | sed 's/ \$//') = 'radiohead root' ] 2>/dev/null || [ \"\$(awk -F: '\$7 !~ /nologin|false|sync|shutdown|halt/ {print \$1}' $M/etc/passwd | sort | tr '\n' ' ')\" = 'radiohead root ' ]"
chk "sshd: passwords off"                     grep -qx 'PasswordAuthentication no' "$M/etc/ssh/sshd_config.d/10-radiohead.conf"
chk "sshd: root login off"                    grep -qx 'PermitRootLogin no' "$M/etc/ssh/sshd_config.d/10-radiohead.conf"
chk "sshd: no later drop-in turns passwords back on" not grep -rqiE '^\s*PasswordAuthentication\s+yes' "$M/etc/ssh/sshd_config" "$M/etc/ssh/sshd_config.d"
chk "no SSH key is built in (the owner's comes at first boot)" not test -s "$M/home/radiohead/.ssh/authorized_keys"
chk "authorized_keys is private to the admin"  sh -c "[ \$(stat -c %a:%u $M/home/radiohead/.ssh/authorized_keys) = 600:1000 ]"
chk "ssh service enabled"                     sh -c "find $M/etc/systemd/system -name 'ssh.service' -o -name 'sshd.service' | grep -q ."

echo "== firewall"
chk "nftables enabled"                        enabled 'nftables.service'
chk "input policy is drop"                    grep -q 'hook input priority 0; policy drop' "$M/etc/nftables.conf"
chk "ssh only from the management set"        grep -q 'ip saddr @mgmt4 tcp dport 22 accept' "$M/etc/nftables.conf"
chk "management set merges overlapping entries (a server inside an allowed network)" grep -qx '        auto-merge' "$M/etc/nftables.conf"
chk "no rule accepts ssh from anywhere"       not grep -Eq '^\s*tcp dport (22|ssh) accept' "$M/etc/nftables.conf"
chk "default management set: the private address ranges only" grep -qx 'elements = { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }' "$M/etc/radiohead/nft-mgmt.nft"

echo "== network defaults (blank slate)"
chk "no Wi-Fi network or server address built in" sh -c "grep -qx 'DEFAULT_WIFI_SSID=' $M/etc/radiohead/build.env && grep -qx 'DEFAULT_SERVER_ADDR=' $M/etc/radiohead/build.env"
chk "wired: DHCP first, private to root"      sh -c "[ \$(stat -c %a:%u $M/etc/radiohead/nm-defaults/wired-dhcp.nmconnection) = 600:0 ] && grep -qx 'autoconnect-priority=20' $M/etc/radiohead/nm-defaults/wired-dhcp.nmconnection"
chk "wired: link-local fallback for a direct cable" sh -c "grep -qx 'method=link-local' $M/etc/radiohead/nm-defaults/wired-direct.nmconnection && grep -qx 'never-default=true' $M/etc/radiohead/nm-defaults/wired-direct.nmconnection"
chk "saved connections are kept on the data partition" grep -qx 'path=/data/radiohead/nm' "$M/etc/NetworkManager/conf.d/10-radiohead.conf"
chk "command to replace or remove this box's Wi-Fi key" test -x "$M/usr/local/sbin/radiohead-wifi-key"
chk "that command never takes the key as an argument" not grep -Eq 'key="?\$\{?[0-9@*]' "$M/usr/local/sbin/radiohead-wifi-key"
chk "no fixed private address in the network set-up" not grep -rqE 'address1=|NTP=[0-9]' "$M/etc/radiohead/nm-defaults" "$M/etc/systemd/timesyncd.conf.d"
chk "each interface answers only for its own address" grep -qx 'net.ipv4.conf.all.arp_ignore=1' "$M/etc/sysctl.d/60-radiohead-net.conf"
chk "no internet time: no server until one is given, no fallback pool" sh -c "grep -qx 'NTP=' $M/etc/systemd/timesyncd.conf.d/10-radiohead.conf && grep -qx 'FallbackNTP=' $M/etc/systemd/timesyncd.conf.d/10-radiohead.conf"
chk "time service enabled"                    sh -c "find $M/etc/systemd/system -name systemd-timesyncd.service -type l | grep -q ."
chk "saved clock kept on the data partition"  grep -Eq '^/data/timesync[[:space:]]+/var/lib/systemd/timesync[[:space:]]+none[[:space:]]+bind' "$M/etc/fstab"

echo "== nothing fetches or updates on its own"
for u in apt-daily.timer apt-daily-upgrade.timer rpi-eeprom-update.service; do chk "$u is masked" masked "$u"; done
chk "apt periodic jobs disabled"              grep -q 'APT::Periodic::Enable "0"' "$M/etc/apt/apt.conf.d/99radiohead-no-auto"
chk "no unattended-upgrades package"          not test -e "$M/usr/bin/unattended-upgrade"

echo "== card wear and power loss"
chk "journal kept in memory"                  grep -qx 'Storage=volatile' "$M/etc/systemd/journald.conf.d/10-radiohead.conf"
chk "swap is memory-only (zram)"              grep -qx 'Mechanism=zram' "$M/etc/rpi/swap.conf.d/10-radiohead.conf"
chk "no swap file in the image"               not ls "$M/var/swap" "$M/swapfile"
chk "no swap entry in fstab"                  not grep -Eq '\sswap\s' "$M/etc/fstab"

echo "== watchdog and services"
chk "hardware watchdog enabled in config.txt" grep -qx 'dtparam=watchdog=on' "$M/boot/firmware/config.txt"
chk "systemd watchdog configured"             grep -qx 'RuntimeWatchdogSec=15s' "$M/etc/systemd/system.conf.d/10-radiohead-watchdog.conf"
for u in bluetooth.service ModemManager.service; do chk "$u is masked" masked "$u"; done
echo "== optional receivers are installed but off"
chk "ADS-B decoder installed"                 test -x "$M/usr/bin/readsb"
chk "RTL-SDR tools installed"                 test -x "$M/usr/bin/rtl_test"
chk "packaged decoder service is masked"      masked readsb.service
chk "our ADS-B service is present and not enabled" sh -c "test -s $M/etc/systemd/system/radiohead-adsb.service && ! find $M/etc/systemd/system -path '*wants*' -name radiohead-adsb.service | grep -q ."
chk "no ADS-B switch-on flag in the image"    not test -e "$M/data/radiohead/adsb.enabled"
chk "radio port sets start empty"             not grep -q 'elements' "$M/etc/radiohead/nft-ports.nft"
chk "TV-tuner drivers kept off SDR dongles"   grep -qx 'blacklist dvb_usb_rtl28xxu' "$M/etc/modprobe.d/radiohead-sdr.conf"
chk "boot-time starter for switched-on receivers is enabled" enabled 'radiohead-roles.service'

echo "== going dark and remote management"
chk "dark command present"                    test -x "$M/usr/local/sbin/radiohead-dark"
chk "transmit target enabled, blocked by the dark flag" sh -c "grep -qx 'ConditionPathExists=!/data/radiohead/dark' $M/etc/systemd/system/radiohead-tx.target && find $M/etc/systemd/system -path '*wants*' -name radiohead-tx.target | grep -q ."
chk "saved dark state is applied at every start" grep -qx 'ExecStart=/usr/local/sbin/radiohead-dark boot' "$M/etc/systemd/system/radiohead-roles.service"
chk "image does not ship dark"                not ls "$M/data/radiohead/dark" "$M/data/radiohead/dark-wifi"
chk "Wi-Fi always uses the real hardware address" grep -qx 'wifi.cloned-mac-address=permanent' "$M/etc/NetworkManager/conf.d/10-radiohead.conf"
chk "Wi-Fi never gives up after failed joins" grep -qx 'connection.auth-retries=0' "$M/etc/NetworkManager/conf.d/10-radiohead.conf"
chk "no access-point (hotspot) profile anywhere" not grep -rqE 'mode=ap' "$M/etc/NetworkManager" "$M/etc/radiohead"
chk "admin may run commands without a password prompt (a managing server drives it)" grep -qx 'radiohead ALL=(ALL) NOPASSWD: ALL' "$M/etc/sudoers.d/010-radiohead"

echo "== found on the network"
chk "default host name is radiohead"          sh -c "grep -qx radiohead $M/etc/hostname && grep -qx 'DEFAULT_HOSTNAME=radiohead' $M/etc/radiohead/build.env"
chk "name announced on Ethernet only"         grep -qx 'allow-interfaces=eth0' "$M/etc/avahi/avahi-daemon.conf"
chk "name announcement: no extra services, no wide-area" sh -c "[ -z \"\$(ls -A $M/etc/avahi/services 2>/dev/null)\" ] && grep -qx 'enable-wide-area=no' $M/etc/avahi/avahi-daemon.conf"
chk "name lookups admitted from management addresses only" sh -c "grep -q 'ip saddr @mgmt4 udp dport 5353 accept' $M/etc/nftables.conf && ! grep -Eq '^\s*udp dport 5353 accept' $M/etc/nftables.conf"
chk "interfaces keep the names eth0 and wlan0" sh -c "[ \"\$(readlink $M/etc/systemd/network/99-default.link)\" = /dev/null ]"
chk "hardware-address command present"        test -x "$M/usr/local/sbin/radiohead-hwaddr"

echo "== bookkeeping"
chk "image version recorded"                  test -s "$M/etc/radiohead/image-version"
chk "package list recorded"                   test -s "$M/etc/radiohead/packages.tsv"
chk "build scratch files removed"             sh -c "[ -z \"\$(ls -A $M/tmp)\" ] && ! test -e $M/opt/rh-build"
chk "licenses of the bundled programs are in the image" sh -c "test -s $M/usr/share/doc/radiohead/NOTICE.md && test -s $M/usr/share/doc/radiohead/licenses/Reticulum-License.txt"

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
