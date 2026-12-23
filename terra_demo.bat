@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Стенд рельефа Terra: свободный полёт над миром.
rem ПКМ - взгляд, WASD - полёт, Q и E - вниз и вверх, Shift - быстрее, 1..5 - скорость (пешком ... реактивный),
rem F - автопилот, G - держать высоту, L - уровни LOD, O - следующее поле признака, T и Y - бросить шар и ящик,
rem K - сохранить мир. Аргумент island - мир с островом: terra_demo.bat island
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if /I "%1"=="island" set TERRA_ISLAND=1
"%GODOT%" --path . --resolution 1600x900 res://demo/terra_demo.tscn
