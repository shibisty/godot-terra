@echo off
rem Тесты GDScript (tests\unit\test_*.gd) в godot --headless.
rem   tools\tests\run_all.bat [путь к godot ...console.exe] [--filter подстрока]
rem По умолчанию — своя сборка ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe.
setlocal
set ROOT=%~dp0..\..
set GODOT=%1
if "%GODOT%"=="" set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not "%1"=="" shift
set UD=%TEMP%\terra_test_userdata
if exist "%UD%" rmdir /s /q "%UD%"
mkdir "%UD%"
"%GODOT%" --headless --path "%ROOT%" --import >nul 2>&1
set APPDATA=%UD%
"%GODOT%" --headless --path "%ROOT%" res://tests/run_tests.tscn -- %1 %2 %3 %4
set RC=%ERRORLEVEL%
rmdir /s /q "%UD%"
exit /b %RC%
