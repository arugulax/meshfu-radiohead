#!/bin/bash
# Build the RadioHead image from the pinned Raspberry Pi OS Lite image.
#   sudo image/build.sh [--out build/radiohead.img] [--keep]
# Works on x86-64 through qemu-user (binfmt) or natively on arm64. Needs: root, loop devices,
# systemd-nspawn, sfdisk, e2fsprogs, xz, and the network (base image and apt).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); TOP=$(dirname "$HERE")
. "$HERE/config/build.env"
OUT=$TOP/build/radiohead.img; KEEP=0
while [ $# -gt 0 ]; do case "$1" in --out) OUT=$2; shift 2;; --keep) KEEP=1; shift;; *) echo "unknown option $1" >&2; exit 2;; esac; done
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
PATH=$PATH:/usr/sbin:/sbin
say() { echo "[build $(date +%H:%M:%S)] $*"; }
CACHE=$TOP/cache; mkdir -p "$CACHE" "$(dirname "$OUT")"
MNT=$(mktemp -d /var/tmp/radiohead-mnt.XXXXXX); LOOP=""
cleanup() {
  set +e
  mountpoint -q "$MNT/boot/firmware" && umount "$MNT/boot/firmware"
  mountpoint -q "$MNT/data" && umount "$MNT/data"
  mountpoint -q "$MNT" && umount "$MNT"
  [ -n "$LOOP" ] && losetup -d "$LOOP"
  rmdir "$MNT" 2>/dev/null
}
trap cleanup EXIT

say "base image"
if [ ! -f "$CACHE/base.img.xz" ]; then curl -fL --retry 3 -o "$CACHE/base.img.xz.part" "$BASE_URL" && mv "$CACHE/base.img.xz.part" "$CACHE/base.img.xz"; fi
echo "$BASE_SHA256  $CACHE/base.img.xz" | sha256sum -c --quiet - || { echo "base image checksum does not match the pin" >&2; exit 1; }
xz -dc -T0 "$CACHE/base.img.xz" > "$OUT"

say "partitions: fixed root, small data partition"
START2=$(sfdisk -d "$OUT" | awk '/img2|\.img2 / || $1 ~ /2$/ {for(i=1;i<=NF;i++) if($i=="start=") {gsub(",","",$(i+1)); print $(i+1)}}' | head -1)
[ -n "$START2" ] || { echo "could not read the partition table" >&2; exit 1; }
ROOT_SECT=$((ROOT_SIZE_MIB*2048)); DATA_SECT=$((DATA_SIZE_MIB*2048))
truncate -s $(( (START2 + ROOT_SECT + DATA_SECT + 2048) * 512 )) "$OUT"
echo ", $ROOT_SECT" | sfdisk --no-reread -q -N 2 "$OUT"
echo "$((START2 + ROOT_SECT)), $DATA_SECT, 83" | sfdisk --no-reread -q --append "$OUT"
LOOP=$(losetup -fP --show "$OUT")
e2fsck -fy "${LOOP}p2" >/dev/null || true
resize2fs "${LOOP}p2" >/dev/null
mkfs.ext4 -q -L rhdata -m 1 "${LOOP}p3"
DISKID=$(sfdisk -d "$OUT" | awk -F'0x' '/label-id/{print $2}')

say "mount and overlay"
mount "${LOOP}p2" "$MNT"; mount "${LOOP}p1" "$MNT/boot/firmware"; mkdir -p "$MNT/data"; mount "${LOOP}p3" "$MNT/data"
cp -a --no-preserve=ownership "$HERE/overlay/." "$MNT/"
chown -R 0:0 "$MNT/etc/radiohead" "$MNT/etc/sudoers.d/010-radiohead" "$MNT/usr/local/sbin" "$MNT/etc/nftables.conf"
VERSION="$(date -u +%Y.%m.%d-%H%M)-$(git -C "$TOP" rev-parse --short HEAD 2>/dev/null || echo nogit)$(git -C "$TOP" diff --quiet 2>/dev/null || echo -dirty)"
echo "$VERSION" > "$MNT/etc/radiohead/image-version"
grep -v '^#' "$HERE/config/build.env" | grep -E '^(ADMIN_USER|DEFAULT_|MESHTASTICD_|OPENHOP_|LORAHAM_|RETICULUM_)' > "$MNT/etc/radiohead/build.env"
install -d "$MNT/opt/rh-build"; cp -r "$TOP/LICENSES" "$MNT/opt/rh-build/LICENSES"; cp "$TOP/NOTICE.md" "$MNT/opt/rh-build/NOTICE.md"
cp "$HERE/../vendor/$OPENHOP_VENV" "$MNT/opt/rh-build/openhop-venv.tar.gz"
cp "$HERE/../vendor/$LORAHAM_DAEMON" "$MNT/opt/rh-build/loraham-daemon.tar.gz"
cp "$HERE/../vendor/$RETICULUM_VENV" "$MNT/opt/rh-build/reticulum-venv.tar.gz"
cp -r "$HERE/../vendor/loraham-rns" "$MNT/opt/rh-build/loraham-rns"
cp "$HERE/packages.txt" "$MNT/opt/rh-build/packages.txt"; install -m 755 "$HERE/provision.sh" "$MNT/opt/rh-build/provision.sh"

say "boot partition"
rm -f "$MNT/boot/firmware/user-data" "$MNT/boot/firmware/meta-data" "$MNT/boot/firmware/network-config"
sed -i -e 's/ resize\b//' -e 's/ init=[^ ]*//' -e 's/ quiet//' "$MNT/boot/firmware/cmdline.txt"
grep -q radiohead "$MNT/boot/firmware/config.txt" || cat >> "$MNT/boot/firmware/config.txt" <<'EOT'

# --- radiohead ---
[all]
dtparam=watchdog=on
dtoverlay=disable-bt
EOT
cp "$HERE/firstboot/radiohead.conf.example" "$MNT/boot/firmware/radiohead.conf.example"
cat > "$MNT/etc/fstab" <<EOT
proc                  /proc           proc  defaults                       0 0
PARTUUID=$DISKID-01   /boot/firmware  vfat  ro,defaults,noatime            0 2
PARTUUID=$DISKID-02   /               ext4  defaults,noatime               0 1
PARTUUID=$DISKID-03   /data           ext4  defaults,noatime,commit=30,nofail,x-systemd.device-timeout=20  0 2
/data/timesync        /var/lib/systemd/timesync  none  bind,nofail,x-systemd.requires-mounts-for=/data  0 0
tmpfs                 /tmp            tmpfs nosuid,nodev,size=128m         0 0
EOT

say "provision inside the image (emulated on $(uname -m))"
mount -o remount,rw "$MNT/boot/firmware"
systemd-nspawn -q -D "$MNT" --resolv-conf=replace-host --setenv=LC_ALL=C /opt/rh-build/provision.sh

say "seal"
cp "$MNT/etc/radiohead/packages.tsv" "$OUT.packages.tsv"
rm -rf "$MNT/opt/rh-build" "$MNT/tmp/"* ; : > "$MNT/etc/machine-id"
sync; umount "$MNT/boot/firmware" "$MNT/data" "$MNT"
e2fsck -fy "${LOOP}p2" >/dev/null || true; zerofree "${LOOP}p2" 2>/dev/null || true
losetup -d "$LOOP"; LOOP=""
{ echo "image_version=$VERSION"; echo "base_url=$BASE_URL"; echo "base_sha256=$BASE_SHA256"; echo "built_on=$(uname -m)"; echo "image_sha256=$(sha256sum "$OUT" | cut -d' ' -f1)"; } > "$OUT.manifest"
say "built $OUT ($(du -h "$OUT" | cut -f1)), version $VERSION"
