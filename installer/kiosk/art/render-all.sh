#!/bin/sh
# Every picture of the installer, from the scenes in this folder: ./render-all.sh WORK
# It takes about two hours at idle priority on The Beast (render.sh). Then ./convert.sh WORK makes the final files.
set -eu
cd "$(dirname "$0")"
work=$1
mkdir -p "$work/png"
python3 - "$work" <<'PY'
import json, sys
sets = {'stills': [dict(name=pose, pose=pose, spp=128) for pose in ('start', 'offline', 'disk', 'you', 'review', 'done', 'doneoff')],
        'rows': [dict(name=f'l{level:03}', pose='install', level=level, spp=112) for level in range(2, 100, 2)]}
for move in ('start right', 'left disk', 'disk you', 'you up', 'above review', 'review install'):
    a, b = move.split()
    sets[f'{a}-{b}'] = [dict(name=f'{a}_{b}_{i:02}', move=[a, b], i=i, n=16, width=1600, spp=48) for i in range(1, 17)]
for name, jobs in sets.items():
    with open(f'{sys.argv[1]}/{name}.json', 'w') as out:
        json.dump(jobs, out)
PY
for jobs in "$work"/*.json; do
  ./render.sh 11 "$work/png" shots.py x.py mark.svg "$jobs" -- "$(basename "$jobs")"
done
./render.sh 11 "$work/png" base.py x.py mark.svg ../assets/arch-linux.svg -- reed 0 front 2880 96 base-nixos nix
./render.sh 11 "$work/png" base.py x.py mark.svg ../assets/arch-linux.svg -- reed 0 front 2880 96 base-arch arch
