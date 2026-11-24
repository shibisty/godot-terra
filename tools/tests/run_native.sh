#!/bin/sh
# Юнит-тесты чистого C++ ядра terracore (doctest, без Godot): g++ с ASan/UBSan.
#   sh tools/tests/run_native.sh [--no-sanitize] [-- аргументы doctest]
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SAN=1
ARGS=""
while [ $# -gt 0 ]; do
	case "$1" in
		--no-sanitize) SAN=0 ;;
		--) shift; ARGS="$*"; break ;;
		*) echo "unknown option $1"; exit 2 ;;
	esac
	shift
done
CXX=${CXX:-g++}
NT="$ROOT/native/terracore"
OUT="$NT/tests/build"
mkdir -p "$OUT"
FLAGS="-std=c++17 -O1 -g -Wall -fwrapv"
[ $SAN = 1 ] && FLAGS="$FLAGS -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined"
echo "== terracore C++ unit tests ($CXX, sanitizers: $SAN)"
# shellcheck disable=SC2086
$CXX $FLAGS -I"$NT/src" -I"$NT/tests" "$NT/tests/test_main.cpp" "$NT/tests/test_tile_codec.cpp" "$NT/tests/test_card_shape.cpp" "$NT/tests/test_voxel_blocks.cpp" "$NT/tests/test_river_path.cpp" \
	"$NT/src/tile_codec.cpp" "$NT/src/terrain_gen.cpp" "$NT/src/brush.cpp" "$NT/src/cdlod.cpp" "$NT/src/fields.cpp" "$NT/src/surface_tex.cpp" "$NT/src/zones.cpp" "$NT/src/erosion.cpp" "$NT/src/areas.cpp" "$NT/src/relief_image.cpp" "$NT/src/material_lab.cpp" "$NT/src/spectral.cpp" "$NT/src/card_shape.cpp" "$NT/src/voxel_chunk.cpp" -lpthread -lm -o "$OUT/terracore_tests"
# shellcheck disable=SC2086
"$OUT/terracore_tests" $ARGS
