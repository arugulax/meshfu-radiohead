#!/bin/bash
# Run the first-boot script inside a COPY of the image (emulated, not booted), once with a good
# config and once with a bad one, and check what it did. The Pi-only parts (reboot, partition grow,
# live firewall check) are stood in for; they are proven on the device.
#   sudo tests/firstboot_trial.sh build/radiohead.img
set -u
IMG=${1:?image}; PATH=$PATH:/usr/sbin:/sbin
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
W=$(mktemp -d /var/tmp/radiohead-fb.XXXXXX); M=$W/mnt; mkdir $M
printf '#!/bin/sh\nexit 0\n' > $W/nft; chmod 755 $W/nft
pass=0; fail=0
ok() { pass=$((pass+1)); echo "ok    $*"; }; bad() { fail=$((fail+1)); echo "FAIL  $*"; }
chk() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
not() { ! "$@"; }
run_case() {  # name, conf text, authorized_keys text
  cp --sparse=always "$IMG" $W/img; L=$(losetup -fP --show $W/img)
  mount ${L}p2 $M; mount ${L}p1 $M/boot/firmware; mount ${L}p3 $M/data
  printf '%s' "$2" > $M/boot/firmware/radiohead.conf
  [ -n "$3" ] && printf '%s\n' "$3" > $M/boot/firmware/authorized_keys
  systemd-nspawn -q -D $M --bind-ro=$W/nft:/usr/sbin/nft --setenv=RADIOHEAD_NO_REBOOT=1 /usr/local/sbin/radiohead-firstboot > $W/$1.log 2>&1
  echo "rc=$?" >> $W/$1.log
}
end_case() { umount $M/boot/firmware $M/data $M; losetup -d $L; rm -f $W/img; }
# a throwaway key made for this run only; its private half is deleted with the work folder
ssh-keygen -q -t ed25519 -N "" -C trial@example -f $W/trialkey; KEY=$(cat $W/trialkey.pub)

echo "== good config"
run_case good $'HOSTNAME=rh-trial\nTIMEZONE=America/Chicago\nWIFI_COUNTRY=US\nWIFI_SSID=trial-net\nWIFI_PSK=correct horse battery\nSERVER_ADDR=192.168.50.10\nNTP_SERVER=192.168.50.10\nMGMT_ALLOW=192.168.50.0/24\n' "$KEY"
chk "script exits cleanly"                  grep -qx 'rc=0' $W/good.log
chk "no error file written"                 not test -e $M/boot/firmware/radiohead-firstboot-error.txt
chk "hostname set"                          grep -qx rh-trial $M/etc/hostname
chk "hosts entry set"                       grep -q '^127.0.1.1 rh-trial$' $M/etc/hosts
chk "time zone set"                         sh -c "[ \"\$(readlink $M/etc/localtime)\" = /usr/share/zoneinfo/America/Chicago ]"
chk "radio country on the kernel command line" grep -q 'cfg80211.ieee80211_regdom=US' $M/boot/firmware/cmdline.txt
chk "Wi-Fi switch saved as on"              grep -qx 'WirelessEnabled=true' $M/var/lib/NetworkManager/NetworkManager.state
chk "SSH host keys created"                 test -s $M/etc/ssh/ssh_host_ed25519_key
chk "Wi-Fi profile written, private"        sh -c "[ \$(stat -c %a:%u $M/data/radiohead/nm/wifi.nmconnection) = 600:0 ]"
chk "Wi-Fi profile has the network name and key" sh -c "grep -qx 'ssid=trial-net' $M/data/radiohead/nm/wifi.nmconnection && grep -qx 'psk=correct horse battery' $M/data/radiohead/nm/wifi.nmconnection"
chk "Wi-Fi profile keeps retrying after failed joins" grep -qx 'auth-retries=0' $M/data/radiohead/nm/wifi.nmconnection
chk "Wi-Fi key erased from the boot partition" grep -qx 'WIFI_PSK=' $M/boot/firmware/radiohead.conf
chk "management set is the server plus the given network" grep -qx 'elements = { 192.168.50.10, 192.168.50.0/24 }' $M/etc/radiohead/nft-mgmt.nft
chk "server address recorded"               grep -qx 192.168.50.10 $M/etc/radiohead/server-addr
chk "time server set"                       grep -qx 'NTP=192.168.50.10' $M/etc/systemd/timesyncd.conf.d/10-radiohead.conf
chk "the owner's SSH key is installed"      grep -qF "$KEY" $M/home/radiohead/.ssh/authorized_keys
chk "first boot marked done"                test -s $M/etc/radiohead/firstboot.done
chk "first-boot unit disabled"              not test -L $M/etc/systemd/system/sysinit.target.wants/radiohead-firstboot.service
chk "read-only system switched on for next boot" grep -q 'overlayroot=tmpfs:recurse=0' $M/boot/firmware/cmdline.txt
chk "command line is still one line"        sh -c "[ \$(wc -l < $M/boot/firmware/cmdline.txt) -le 1 ]"
chk "data folders created"                  test -d $M/data/radiohead
chk "wired profiles copied to the data partition, private" sh -c "[ \$(stat -c %a $M/data/radiohead/nm/wired-dhcp.nmconnection) = 600 ] && [ \$(stat -c %a $M/data/radiohead/nm) = 700 ] && test -s $M/data/radiohead/nm/wired-direct.nmconnection"
chk "no leftover temporary key file"        sh -c "! ls -A $M/data/radiohead/nm | grep -q '^\.wifi'"
end_case

echo "== replacing and removing the Wi-Fi key afterwards"
cp --sparse=always "$IMG" $W/img; L=$(losetup -fP --show $W/img)
mount ${L}p2 $M; mount ${L}p1 $M/boot/firmware; mount ${L}p3 $M/data
# --pipe: pass our standard input through (the default gives the container no input at all)
nsp() { systemd-nspawn -q --pipe -D $M --bind-ro=$W/nft:/usr/sbin/nft "$@"; }
nsp /usr/local/sbin/radiohead-wifi-key status > $W/k0.log 2>&1; echo "rc=$?" >> $W/k0.log
chk "status with no key yet: exit 0 and says so" sh -c "grep -qx 'rc=0' $W/k0.log && grep -q 'no key saved' $W/k0.log"
nsp /usr/local/sbin/radiohead-hwaddr > $W/h0.log 2>&1; echo "rc=$?" >> $W/h0.log
chk "hardware-address command exits 0"      grep -qx 'rc=0' $W/h0.log
printf 'first key 12345\n' | nsp /usr/local/sbin/radiohead-wifi-key set > $W/k0b.log 2>&1; echo "rc=$?" >> $W/k0b.log
chk "set with no network name anywhere: refused with exit 2" sh -c "grep -qx 'rc=2' $W/k0b.log && ! test -e $M/data/radiohead/nm/wifi.nmconnection"
printf 'first key 12345\n' | nsp /usr/local/sbin/radiohead-wifi-key set trial-net > $W/k1.log 2>&1
chk "set: saved with the given network name" sh -c "grep -qx 'ssid=trial-net' $M/data/radiohead/nm/wifi.nmconnection && grep -qx 'psk=first key 12345' $M/data/radiohead/nm/wifi.nmconnection"
printf 'second key 67890\n' | nsp /usr/local/sbin/radiohead-wifi-key set > $W/k2.log 2>&1
chk "set again: the new key replaces the old" sh -c "grep -qx 'psk=second key 67890' $M/data/radiohead/nm/wifi.nmconnection && ! grep -q 'first key' $M/data/radiohead/nm/wifi.nmconnection"
chk "the key is not echoed in the command's output" sh -c "! grep -q 'key 12345\|key 67890' $W/k1.log $W/k2.log"
printf 'short\n' | nsp /usr/local/sbin/radiohead-wifi-key set > $W/k3.log 2>&1; echo "rc=$?" >> $W/k3.log
chk "a too-short key is refused and the saved one kept" sh -c "grep -qx 'rc=2' $W/k3.log && grep -qx 'psk=second key 67890' $M/data/radiohead/nm/wifi.nmconnection"
nsp /usr/local/sbin/radiohead-wifi-key forget > $W/k4.log 2>&1
chk "forget: the key file is gone"           not test -e $M/data/radiohead/nm/wifi.nmconnection
umount $M/boot/firmware $M/data $M; losetup -d $L; rm -f $W/img

echo "== going dark (state handling; real radios and Wi-Fi are proven on the device)"
cp --sparse=always "$IMG" $W/img; L=$(losetup -fP --show $W/img)
mount ${L}p2 $M; mount ${L}p1 $M/boot/firmware; mount ${L}p3 $M/data
nsp /usr/local/sbin/radiohead-dark status > $W/d0.log 2>&1
chk "status starts as normal"               grep -qx normal $W/d0.log
nsp /usr/local/sbin/radiohead-dark on > $W/d1.log 2>&1; echo "rc=$?" >> $W/d1.log
chk "on: exit 0 and prints dark"            sh -c "grep -qx 'rc=0' $W/d1.log && grep -qx dark $W/d1.log"
chk "on: flag saved on the data partition"  test -e $M/data/radiohead/dark
chk "on: Wi-Fi flag not set"                not test -e $M/data/radiohead/dark-wifi
nsp /usr/local/sbin/radiohead-dark on --wifi > $W/d2.log 2>&1; echo "rc=$?" >> $W/d2.log
chk "on --wifi without a wired link: refused with exit 3" grep -qx 'rc=3' $W/d2.log
chk "refusal leaves Wi-Fi flag unset"       not test -e $M/data/radiohead/dark-wifi
nsp /usr/local/sbin/radiohead-dark boot > $W/d3.log 2>&1; echo "rc=$?" >> $W/d3.log
chk "boot step keeps the dark state"        sh -c "grep -qx 'rc=0' $W/d3.log && test -e $M/data/radiohead/dark"
nsp /usr/local/sbin/radiohead-dark off > $W/d4.log 2>&1; echo "rc=$?" >> $W/d4.log
chk "off: exit 0, prints normal, flags gone" sh -c "grep -qx 'rc=0' $W/d4.log && grep -qx normal $W/d4.log && ! test -e $M/data/radiohead/dark"
nsp /usr/local/sbin/radiohead-dark sideways > $W/d5.log 2>&1; echo "rc=$?" >> $W/d5.log
chk "unknown word: exit 2, nothing changed" sh -c "grep -qx 'rc=2' $W/d5.log && ! test -e $M/data/radiohead/dark"
umount $M/boot/firmware $M/data $M; losetup -d $L; rm -f $W/img

echo "== bad config (unknown key, bad host name, short Wi-Fi key, bad address, junk SSH key)"
run_case bad $'HOSTNAME=bad_name!\nWIFI_SSID=x\nWIFI_PSK=short\nSERVER_ADDR=10.42.0.999x\nNTP_SERVER=bad server!\nSURPRISE=1\n' "not-a-key"
chk "script still exits cleanly (boot is not blocked)" grep -qx 'rc=0' $W/bad.log
chk "error file written to the boot partition" test -s $M/boot/firmware/radiohead-firstboot-error.txt
for w in "unknown key 'SURPRISE'" "not a valid host name" "WIFI_PSK: the key must be 8 to 63" "is not an IPv4 address" "NTP_SERVER 'bad server!'" "not a valid public key"; do
  chk "error file names: $w"                grep -q "$w" $M/boot/firmware/radiohead-firstboot-error.txt
done
chk "left armed: not marked done"           not test -e $M/etc/radiohead/firstboot.done
chk "left armed: unit still enabled"        test -L $M/etc/systemd/system/sysinit.target.wants/radiohead-firstboot.service
chk "read-only system NOT switched on"      not grep -q 'overlayroot=' $M/boot/firmware/cmdline.txt
chk "no Wi-Fi profile written from the bad key" not test -e $M/data/radiohead/nm/wifi.nmconnection
chk "management set kept at the built-in default" grep -qx 'elements = { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }' $M/etc/radiohead/nft-mgmt.nft
chk "junk key was not added"                not grep -q 'not-a-key' $M/home/radiohead/.ssh/authorized_keys
chk "no server address recorded"            not test -e $M/etc/radiohead/server-addr
chk "short Wi-Fi key erased from the boot partition anyway" grep -qx 'WIFI_PSK=' $M/boot/firmware/radiohead.conf
end_case

echo "== nothing on the card at all (blank slate, no SSH key)"
run_case none "" ""
rm -f $M/boot/firmware/radiohead.conf
chk "script exits cleanly (boot is not blocked)" grep -qx 'rc=0' $W/none.log
chk "error file says no SSH key is installed" grep -q 'no SSH public key is installed' $M/boot/firmware/radiohead-firstboot-error.txt
chk "left armed and not sealed, so adding a key and restarting finishes" sh -c "! test -e $M/etc/radiohead/firstboot.done && ! grep -q overlayroot= $M/boot/firmware/cmdline.txt"
chk "default host name is radiohead"        grep -qx radiohead $M/etc/hostname
chk "no Wi-Fi joined without a network and password" not test -e $M/data/radiohead/nm/wifi.nmconnection
chk "management set is the private ranges"  grep -qx 'elements = { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }' $M/etc/radiohead/nft-mgmt.nft
chk "no server address, no time server"     sh -c "! test -e $M/etc/radiohead/server-addr && grep -qx 'NTP=' $M/etc/systemd/timesyncd.conf.d/10-radiohead.conf"
chk "saved-clock folder made on the data partition" test -d $M/data/timesync
end_case

echo "== only an SSH key given (the smallest working set-up: Ethernet only)"
run_case keyonly "" "$KEY"
chk "script exits cleanly"                  grep -qx 'rc=0' $W/keyonly.log
chk "no error file"                         not test -e $M/boot/firmware/radiohead-firstboot-error.txt
chk "marked done and sealed"                sh -c "test -s $M/etc/radiohead/firstboot.done && grep -q overlayroot= $M/boot/firmware/cmdline.txt"
chk "no Wi-Fi profile"                      not test -e $M/data/radiohead/nm/wifi.nmconnection
end_case

echo "== Wi-Fi name and password with a key (the usual case)"
run_case wifi $'WIFI_SSID=trial-net\nWIFI_PSK=trial test password\n' "$KEY"
chk "script exits cleanly"                  grep -qx 'rc=0' $W/wifi.log
chk "joins the named network"               grep -qx 'ssid=trial-net' $M/data/radiohead/nm/wifi.nmconnection
chk "password erased from the boot partition" grep -qx 'WIFI_PSK=' $M/boot/firmware/radiohead.conf
chk "marked done and sealed"                sh -c "test -s $M/etc/radiohead/firstboot.done && grep -q overlayroot= $M/boot/firmware/cmdline.txt"
end_case
echo; echo "$pass passed, $fail failed"; [ $fail = 0 ] || { echo "logs: $W"; exit 1; }
rm -rf $W
