#!/bin/sh
# usage: render.sh THREADS OUTDIR SCRIPT.py [more files...] [-- args for the script]
# Runs SCRIPT.py in Blender 5.2.3 (Cycles, CPU) on The Beast at idle priority. The script writes its files to the
# folder in $OUT (use $THREADS for Cycles' fixed thread count); they come back to OUTDIR. ffmpeg and cwebp are on PATH
# there. Blender's messages come back as OUTDIR/SCRIPT.log.
set -eu; T=$1; O=$2; shift 2; F=; while [ $# -gt 0 ] && [ "$1" != -- ]; do F="$F $1"; shift; done; [ $# -gt 0 ] && shift; A="$*"
set -- $F; S=$(basename "$1"); mkdir -p "$O"; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT; cp $F "$d"/
REV=ddb397fda8b255035d717e1d2b9170f57a8edfc7
tar c -C "$d" . | beast-resource run --task "installer mockup art (final)" --ttl 3h -- sh -c 'set -eu; cd "$AGENT_RESOURCE_WORKSPACE"; tar x; export TMPDIR=$PWD HOME=$PWD
B=$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths github:NixOS/nixpkgs/'$REV'#blender 2>/dev/null)/bin/blender
W=$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths github:NixOS/nixpkgs/'$REV'#libwebp github:NixOS/nixpkgs/'$REV'#ffmpeg-headless.bin 2>/dev/null | sed "s|$|/bin|" | paste -sd:); PATH=$W:$PATH
mkdir out; export OUT=$PWD/out THREADS='$T'; chrt --idle 0 nice -n 19 $B -b --factory-startup -P '$S' -- '"$A"' >out/'${S%.py}'.log 2>&1 || true; tar c -C out .' | tar x -C "$O"
grep -E "Error|Traceback" "$O/${S%.py}.log" >&2 || true
