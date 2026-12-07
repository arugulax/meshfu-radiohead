#!/bin/bash
# Runs INSIDE the image at build time (as root, under emulation). Needs the network for apt only.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
. /etc/radiohead/build.env
say() { echo "[provision] $*"; }

say "packages"
apt-get -q update
# first-boot machinery of the stock image is replaced by ours
apt-get -q -y purge cloud-init userconf-pi 2>/dev/null || apt-get -q -y purge cloud-init
apt-get -q -y install --no-install-recommends $(grep -v '^#' /opt/rh-build/packages.txt | tr '\n' ' ')
apt-get -q -y autoremove --purge
rm -rf /etc/cloud /var/lib/cloud

say "meshtastic"
curl -fsSL -o /tmp/meshtasticd.deb "$MESHTASTICD_URL"
echo "$MESHTASTICD_SHA256  /tmp/meshtasticd.deb" | sha256sum -c -
apt-get -q -y install --no-install-recommends /tmp/meshtasticd.deb
rm -f /tmp/meshtasticd.deb
# the packaged unit runs one node from /etc; ours run one per stick from the data partition
systemctl disable meshtasticd.service >/dev/null 2>&1 || true; systemctl mask meshtasticd.service >/dev/null 2>&1 || true
id meshtasticd >/dev/null
# the tools answer by plain name in any session, including a command sent over SSH
for t in radiohead radiohead-dark radiohead-wifi-key radiohead-hwaddr radiohead-adsb radiohead-status radiohead-maint; do
  ln -sf "/usr/local/sbin/$t" "/usr/local/bin/$t"
done

say "meshcore"
# openHop's Python environment, built once on a Pi 4 from the pinned source and versions in vendor/
# (see docs/MODULES.md); it lives at a fixed path
id rhradio >/dev/null 2>&1 || useradd -r -M -d /nonexistent -s /usr/sbin/nologin -G plugdev rhradio
echo "$OPENHOP_VENV_SHA256  /opt/rh-build/openhop-venv.tar.gz" | sha256sum -c -
install -d /opt/radiohead/openhop && tar -xzf /opt/rh-build/openhop-venv.tar.gz -C /opt/radiohead/openhop
/opt/radiohead/openhop/venv/bin/python -c "import repeater, openhop_core"

say "reticulum"
# LoRaHAM daemon 1.7.3 (owns the stick) and Reticulum 1.6.1 with the LoRaHAM interface; both built
# once on a Pi 4 from the pinned sources in vendor/ (see docs/MODULES.md)
echo "$LORAHAM_DAEMON_SHA256  /opt/rh-build/loraham-daemon.tar.gz" | sha256sum -c -
echo "$RETICULUM_VENV_SHA256  /opt/rh-build/reticulum-venv.tar.gz" | sha256sum -c -
install -d /opt/radiohead/loraham/bin /opt/radiohead/reticulum
tar -xzf /opt/rh-build/loraham-daemon.tar.gz -C /opt/radiohead/loraham/bin
cp -r /opt/rh-build/loraham-rns/py /opt/radiohead/loraham/py
install -m 644 /opt/rh-build/loraham-rns/LoRaDaemonInterface.py /opt/radiohead/loraham/LoRaDaemonInterface.py
tar -xzf /opt/rh-build/reticulum-venv.tar.gz -C /opt/radiohead/reticulum
chown -R root:root /opt/radiohead
/opt/radiohead/loraham/bin/loraham_daemon --version
PYTHONPATH=/opt/radiohead/loraham/py /opt/radiohead/reticulum/venv/bin/python -c "import RNS, loraham_rns.daemon"

say "admin user"
if id pi >/dev/null 2>&1; then userdel -r pi 2>/dev/null || userdel pi; fi
id "$ADMIN_USER" >/dev/null 2>&1 || useradd -m -u 1000 -s /bin/bash -G sudo,plugdev,dialout,adm,netdev "$ADMIN_USER"
passwd -l "$ADMIN_USER" >/dev/null
passwd -l root >/dev/null
# no SSH key is built in: the owner's key comes from authorized_keys on the boot partition at first boot
install -d -m 700 -o "$ADMIN_USER" -g "$ADMIN_USER" "/home/$ADMIN_USER/.ssh"
: > "/home/$ADMIN_USER/.ssh/authorized_keys"
chown "$ADMIN_USER:$ADMIN_USER" "/home/$ADMIN_USER/.ssh/authorized_keys"; chmod 600 "/home/$ADMIN_USER/.ssh/authorized_keys"
chmod 440 /etc/sudoers.d/010-radiohead; visudo -c -q

say "services"
systemctl enable ssh.service nftables.service radiohead-firstboot.service NetworkManager.service >/dev/null
systemctl enable radiohead-roles.service radiohead-tx.target systemd-timesyncd.service >/dev/null
chmod 600 /etc/radiohead/nm-defaults/*.nmconnection
# optional receivers are installed but off: the packaged unit is replaced by ours, started only on request
systemctl disable readsb.service >/dev/null 2>&1 || true; systemctl mask readsb.service >/dev/null 2>&1 || true
systemctl disable radiohead-adsb.service >/dev/null 2>&1 || true
for u in apt-daily.timer apt-daily-upgrade.timer man-db.timer dpkg-db-backup.timer e2scrub_all.timer \
         regenerate_ssh_host_keys.service sshswitch.service userconfig.service rpi-resize.service \
         rpi-eeprom-update.service bluetooth.service hciuart.service \
         ModemManager.service triggerhappy.service triggerhappy.socket systemd-firstboot.service \
         rpi-usb-gadget-ics.service wpa_supplicant@.service; do
  systemctl disable "$u" >/dev/null 2>&1 || true
  systemctl mask "$u" >/dev/null 2>&1 || true
done
# Announce the name radiohead.local, on Ethernet only, so a new box can be found on the wire.
sed -i -e 's/^#\?allow-interfaces=.*/allow-interfaces=eth0/' -e 's/^use-ipv6=.*/use-ipv6=no/' \
       -e 's/^enable-wide-area=.*/enable-wide-area=no/' -e 's/^publish-workstation=.*/publish-workstation=no/' \
       -e 's/^#\?publish-hinfo=.*/publish-hinfo=no/' /etc/avahi/avahi-daemon.conf
grep -qx 'allow-interfaces=eth0' /etc/avahi/avahi-daemon.conf
rm -f /etc/avahi/services/*.service
systemctl enable avahi-daemon.service >/dev/null
# apt must never fetch on its own
cat > /etc/apt/apt.conf.d/99radiohead-no-auto <<'EOT'
APT::Periodic::Enable "0";
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
EOT

say "licenses of the bundled programs"
install -d /usr/share/doc/radiohead
cp -r /opt/rh-build/LICENSES /usr/share/doc/radiohead/licenses
install -m 644 /opt/rh-build/NOTICE.md /usr/share/doc/radiohead/NOTICE.md

say "identity is created per box at first boot, not baked in"
rm -f /etc/ssh/ssh_host_*
: > /etc/machine-id; rm -f /var/lib/dbus/machine-id
echo radiohead > /etc/hostname

say "firewall syntax"
if ! out=$(nft -c -f /etc/nftables.conf 2>&1); then
  # under emulation the kernel interface nft needs is missing; first boot validates on the device
  case "$out" in *Netlink*) say "skipped: cannot be checked under emulation";; *) echo "$out" >&2; exit 1;; esac
fi

say "initramfs with the read-only overlay hook"
update-initramfs -u -k all

say "clean"
apt-get -q clean; rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin /tmp/* /var/tmp/* /var/log/*.log /var/log/apt /root/.bash_history
dpkg-query -W -f '${Package}\t${Version}\t${Architecture}\n' > /etc/radiohead/packages.tsv
say "done"
