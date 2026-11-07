#!/bin/sh
# Тесты GDScript (tests/unit/test_*.gd) в godot --headless; папка данных пользователя — временная.
#   sh tools/tests/run_all.sh [--godot путь] [--filter подстрока] [--junit файл.xml]
# Переменная GODOT — исполняемый файл Godot (по умолчанию godot из PATH). Код возврата 0 — всё зелёное.
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GODOT=${GODOT:-godot}
ARGS=""
while [ $# -gt 0 ]; do
	case "$1" in
		--godot) shift; GODOT="$1" ;;
		*) ARGS="$ARGS $1" ;;
	esac
	shift
done
UD=$(mktemp -d "${TMPDIR:-/tmp}/terra_test_userdata.XXXXXX")
"$GODOT" --headless --path "$ROOT" --import >/dev/null 2>&1
# shellcheck disable=SC2086
XDG_DATA_HOME="$UD" "$GODOT" --headless --path "$ROOT" res://tests/run_tests.tscn -- $ARGS
RC=$?
rm -rf "$UD"
exit $RC
