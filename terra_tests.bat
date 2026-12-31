@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Короткая проверка Terra: импорт, тесты рельефа, погоды и океана, проверка плагина в редакторе без окна, слои на
rem видеокарте и один кадр - январь на мхе (shots\weather_january.png). Окно откроется дважды и закроется само.
rem Полная проверка со всеми кадрами - terra_check.bat. Журнал - terra_tests_run.txt.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
echo terra_tests %DATE% %TIME% > terra_tests_run.txt
echo [%TIME%] import
echo == [%TIME%] import >> terra_tests_run.txt
"%GODOT%" --headless --path . --import >> terra_tests_run.txt 2>&1
echo [%TIME%] tests
echo == [%TIME%] tests >> terra_tests_run.txt
"%GODOT%" --headless --path . res://tests/terra/run.tscn >> terra_tests_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> terra_tests_run.txt
echo [%TIME%] editor
echo == [%TIME%] editor >> terra_tests_run.txt
set TERRA_SELFTEST=1
"%GODOT%" -e --headless --path . res://demo/terra_scene.tscn >> terra_tests_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> terra_tests_run.txt
set TERRA_SELFTEST=
echo [%TIME%] gpu
echo == [%TIME%] gpu >> terra_tests_run.txt
"%GODOT%" --path . --resolution 640x480 res://tests/terra/run.tscn -- --filter gpu_layers >> terra_tests_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> terra_tests_run.txt
echo [%TIME%] shot
echo == [%TIME%] shot >> terra_tests_run.txt
if not exist shots mkdir shots
if not exist shots\.gdignore type nul > shots\.gdignore
set TERRA_ALT=2
set TERRA_LOOK=-25,0
set TERRA_RULES=1
set TERRA_WEATHER=climate,15,12
set TERRA_SHOT=%~dp0shots\weather_january.png
"%GODOT%" --path . --resolution 1600x900 res://demo/terra_demo.tscn >> terra_tests_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> terra_tests_run.txt
echo == [%TIME%] end >> terra_tests_run.txt
echo [%TIME%] end
findstr /C:"passed" /C:"FAIL" /C:"TIMEOUT" /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"TERRA_EDITOR_RESULT" /C:"exit code" terra_tests_run.txt
pause
exit /b 0
