@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Тесты без окна. Аргументы - части имён наборов: run_tests.bat bp_core
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --headless --path . --import > tests_run.txt 2>&1
"%GODOT%" --headless --path . -s tests/run_tests.gd -- %* >> tests_run.txt 2>&1
findstr /B /C:"FAIL" /C:"TESTS:" tests_run.txt
findstr /C:"SCRIPT ERROR" /C:"Parse Error" tests_run.txt
pause
