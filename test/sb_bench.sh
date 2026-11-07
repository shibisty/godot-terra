#!/usr/bin/env bash
# SB4.2: эталонные кадры прибоя в контейнере - те же место (кусок берега Фудзи test/_fuji_profile.gd -> patch.bin),
# ветра и камеры, что surf_bench.bat на ПК (test/surf_bench.gd), но на пробном стенде test/sb_shot.gd (мир Фудзи в
# контейнере не помещается в память). Выход: папка/w<ветер>_<вид>.png + report.txt.
#   bash test/sb_bench.sh <папка> [patch.bin] [ветра через запятую: 10,20,33,75]
G=${GODOT:-/home/claude/tools/Godot_v4.7.2-stable_linux.x86_64}
OUT=${1:-/home/claude/sb/bench/$(date +%F_%H-%M)}
PATCH=${2:-/home/claude/sb/sb3/fuji/patch.bin}
WINDS=${3:-10,20,33,75}
mkdir -p "$OUT"
cd "$(dirname "$0")/.."
: > "$OUT/report.txt"
for w in $(echo "$WINDS" | tr , " "); do
  for v in "eye shore 1.7 0" "high shore 12 20" "side shore_side 0 0" "top shore_top 0 0"; do
    set -- $v
    QUALITY=${QUALITY:-3} SB_PATCH=$PATCH SB_WIND=$w SB_CAMH=$3 SB_BACK=$4 timeout 1500 xvfb-run -a -s "-screen 0 960x540x24" "$G" --resolution 960x540 --path . \
      -s test/sb_shot.gd -- "$OUT/w${w}_$1.png" $2 60 0,1 0 2>&1 | grep -E "^shot|^sys" | sed "s|^|w$w $1: |" >> "$OUT/report.txt"
  done
done
echo "готово: $OUT"
