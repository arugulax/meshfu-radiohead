#!/bin/bash
# Build, test and compress in one go. Run as root from the repo top:  sudo image/release.sh
# Leaves build/radiohead-<version>.img.xz with its checksum only when the build and both test sets pass.
set -u
TOP=$(cd "$(dirname "$0")/.." && pwd); cd "$TOP"
B=build
bash image/build.sh > $B/build.log 2>&1; rc=$?; echo "rc=$rc" >> $B/build.log
[ $rc = 0 ] || { echo "build failed, see $B/build.log"; exit 1; }
bash tests/check_image.sh $B/radiohead.img > $B/check.log 2>&1 || { echo "image checks failed, see $B/check.log"; exit 1; }
bash tests/firstboot_trial.sh $B/radiohead.img > $B/trial.log 2>&1 || { echo "first-boot trial failed, see $B/trial.log"; exit 1; }
V=$(grep '^image_version=' $B/radiohead.img.manifest | cut -d= -f2)
xz -T0 -6 -c $B/radiohead.img > $B/radiohead-$V.img.xz
( cd $B && sha256sum radiohead-$V.img.xz > radiohead-$V.img.xz.sha256 )
echo "released $B/radiohead-$V.img.xz"
tail -n 1 $B/check.log $B/trial.log
