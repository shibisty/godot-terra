@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Кадры стенда ocean_demo: берег с накатом (ocean_beach, ocean_beach_storm), прибой (ocean_tube) и волна-убийца
rem (ocean_rogue), папка shots.
rem Журнал - ocean_shots_run.txt. Окно стенда откроется четыре раза и закроется само.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
if not exist shots\.gdignore type nul > shots\.gdignore
echo ocean_shots %DATE% %TIME% > ocean_shots_run.txt
echo [%TIME%] import
call :run 600 "--headless --path . --import"
echo [%TIME%] ocean_beach
set TERRA_OCEAN_VIEW=beach
set TERRA_OCEAN_BF=4
set TERRA_SHOT=%~dp0shots\ocean_beach.png
call :run 300 "--path . --resolution 1600x900 res://demo/ocean_demo.tscn"
echo [%TIME%] ocean_beach_storm
set TERRA_OCEAN_VIEW=beach
set TERRA_OCEAN_BF=8
set TERRA_SHOT=%~dp0shots\ocean_beach_storm.png
call :run 300 "--path . --resolution 1600x900 res://demo/ocean_demo.tscn"
echo [%TIME%] ocean_tube
set TERRA_OCEAN_VIEW=tube
set TERRA_OCEAN_BF=4
set TERRA_SHOT=%~dp0shots\ocean_tube.png
call :run 300 "--path . --resolution 1600x900 res://demo/ocean_demo.tscn"
echo [%TIME%] ocean_rogue
set TERRA_OCEAN_VIEW=rogue
set TERRA_OCEAN_BF=8
set TERRA_SHOT=%~dp0shots\ocean_rogue.png
call :run 300 "--path . --resolution 1600x900 res://demo/ocean_demo.tscn"
echo [%TIME%] end
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"TERRA_" /C:"BP_TIMEOUT" /C:"exit code" ocean_shots_run.txt
pause
exit /b 0

rem запуск Godot с пределом времени, секунды - первый аргумент, аргументы Godot - второй
:run
set RUN_ARGS=%~2
set RUN_LIMIT=%1
powershell -NoProfile -Command "[Console]::OutputEncoding = [Text.Encoding]::UTF8; $p = Start-Process -FilePath $env:GODOT -ArgumentList $env:RUN_ARGS -NoNewWindow -PassThru -RedirectStandardOutput 'ocean_step_run.txt' -RedirectStandardError 'ocean_step_err_run.txt'; $null = $p.Handle; if (-not $p.WaitForExit([int]$env:RUN_LIMIT * 1000)) { $p.Kill(); 'BP_TIMEOUT after ' + $env:RUN_LIMIT + ' s: ' + $env:RUN_ARGS } else { 'exit code ' + $p.ExitCode }" >> ocean_shots_run.txt 2>&1
type ocean_step_run.txt >> ocean_shots_run.txt
type ocean_step_err_run.txt >> ocean_shots_run.txt
exit /b 0
