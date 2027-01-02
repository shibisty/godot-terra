@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Проверка растений и камней: импорт, тесты test_flora и одиннадцать кадров стенда в папке shots (flora_*.png).
rem Сначала один раз собрать библиотеку - particles_native.bat. Журнал - flora_check_run.txt. Окно откроется одиннадцать
rem раз и закроется само.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
if not exist shots\.gdignore type nul > shots\.gdignore
echo flora_check %DATE% %TIME% > flora_check_run.txt
echo [%TIME%] import
"%GODOT%" --headless --path . --import >> flora_check_run.txt 2>&1
echo [%TIME%] tests
"%GODOT%" --headless --path . res://tests/terra/run.tscn -- --filter flora >> flora_check_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> flora_check_run.txt
call :shot species 0.55 clear
call :shot species 0.78 clear
call :shot health 0.55 clear
call :shot species 0.05 snow
call :shot stones 0.05 snow
call :shot shrubs 0.40 clear
call :shot herbs 0.50 clear
call :shot meadow 0.49 clear
call :shot meadow 0.05 snow
call :shot forest 0.50 clear
call :shot glade 0.80 clear
echo [%TIME%] end
findstr /C:"passed" /C:"FAIL" /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"TERRA_" /C:"exit code" flora_check_run.txt
pause
exit /b 0

:shot
echo [%TIME%] shot %1 %2 %3
set TERRA_FLORA_VIEW=%1
set TERRA_FLORA_SEASON=%2
set TERRA_FLORA_WX=%3
set TERRA_SHOT=%~dp0shots\flora_%1_%2_%3.png
"%GODOT%" --path . --resolution 1600x900 res://demo/flora_demo.tscn >> flora_check_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> flora_check_run.txt
exit /b 0
