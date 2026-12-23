#!/bin/sh
# The renders in WORK/png as the installer's files in ../assets: ./convert.sh WORK
# Needs cwebp (libwebp) and a Python with NumPy, Pillow and fontTools.
set -eu
cd "$(dirname "$0")"
png=$1/png art=../assets/art
webp() { mkdir -p "$(dirname "$art/$2")"; cwebp -quiet -sharp_yuv -mt -m 6 -q "$3" "$png/$1.png" -o "$art/$2.webp"; }
for still in start offline disk you review done base-nixos base-arch; do webp "$still" "$still" 88; done
webp doneoff done-dim 88
while read -r render move; do
  for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16; do webp "${render}_$i" "$move/$i" 78; done
done <<MOVES
start_right start-out
left_disk in-disk
disk_you disk-you
you_up you-out
above_review in-review
review_install review-install
MOVES
python3 rows.py "$png" "$art/rows.png"
python3 beam.py ../assets/beam.png
python3 digits.py ../assets/fonts/SpaceGrotesk-Bold.ttf ../assets/fonts/CybexCount-Bold.ttf
