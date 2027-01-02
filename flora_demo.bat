@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Стенд растений Terra: деревья, возраст, здоровье, камни, кусты, травы, луг, лес, опушка. Первый запуск запекает материалы - две-три минуты.
rem ПКМ - взгляд, WASD - полёт, Q и E - вниз и вверх, 1..5 - скорость, H - следующий вид,
rem Z и X - время года, K и L - погода, B и N - ветер, R - другие зёрна.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --headless --path . --import >nul 2>&1
"%GODOT%" --path . --resolution 1600x900 res://demo/flora_demo.tscn
