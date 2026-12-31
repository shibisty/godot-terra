@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Стенд океана Terra: остров и море вокруг.
rem ПКМ - взгляд, WASD - полёт, Q и E - вниз и вверх, Shift - быстрее, 1..5 - скорость, F - автопилот,
rem G - держать высоту, Z и X - ветер слабее и сильнее, C и V - пресет воды, H - к берегу, U - под воду.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . --resolution 1600x900 res://demo/ocean_demo.tscn
