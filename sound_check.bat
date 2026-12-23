@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Проверка звука: тесты (сверка с вебом бит в бит), время рендера примеров на этом ПК (10 с звука каждый),
rem кадры верстака в папку shots и звук ударов частиц. Стенд запускается только с окном: без окна (--headless)
rem на Windows он не выходит (19.12, причина не найдена; окно, тесты и рендер выходят нормально).
rem Запуски стенда ограничены по времени: если процесс не вышел, он закрывается и в журнале пишется BP_TIMEOUT.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
echo sound_check %DATE% %TIME% > sound_check_run.txt
echo [%TIME%] import
echo == [%TIME%] import >> sound_check_run.txt
"%GODOT%" --headless --path . --import >> sound_check_run.txt 2>&1
echo [%TIME%] tests
echo == [%TIME%] tests >> sound_check_run.txt
"%GODOT%" --headless --path . -s tests/run_tests.gd -- sound particles >> sound_check_run.txt 2>&1
echo [%TIME%] render
echo == [%TIME%] render >> sound_check_run.txt
"%GODOT%" --headless --path . -s tests/sound_render.gd -- 10 >> sound_check_run.txt 2>&1
echo [%TIME%] shots
echo == [%TIME%] shots >> sound_check_run.txt
call :shot sound_forest forest "wait:2.5" ru
call :shot sound_storm storm "wait:1,fire:Strike,wait:6" ru
call :shot sound_street_uk street "wait:2,tab:program" uk
echo [%TIME%] particles with sound
echo == [%TIME%] particles with sound >> sound_check_run.txt
set BP_EXAMPLE=
set BP_PLAY=
set BP_PUMP=
set BP_LANG=
set BP_PRESET=rain
set BP_SEED=12345
set BP_SOUND=particles
set BP_SOUND_PUMP=1
set BP_STEPS=wait:3
set BP_SHOT=%~dp0shots\particles_sound.png
call :run 120 "--path . --resolution 1600x900 res://demo/particles_demo.tscn"
echo == [%TIME%] end >> sound_check_run.txt
echo [%TIME%] end
findstr /B /C:"FAIL" /C:"TESTS:" sound_check_run.txt
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"BP_RENDER" /C:"BP_DIAG" /C:"BP_SOUND" /C:"BP_SHOT" /C:"BP_QUIT" /C:"BP_TIMEOUT" /C:"exit code" /C:"== [" sound_check_run.txt
pause
exit /b 0

:shot
set BP_EXAMPLE=%2
set BP_STEPS=%~3
set BP_LANG=%4
set BP_PLAY=1
set BP_PUMP=1
set BP_SHOT=%~dp0shots\%1.png
call :run 120 "--path . --resolution 1600x900 res://demo/sound_demo.tscn"
set BP_SHOT=
exit /b 0

rem запуск Godot с пределом времени, секунды - первый аргумент, аргументы Godot - второй
:run
set RUN_ARGS=%~2
set RUN_LIMIT=%1
powershell -NoProfile -Command "$p = Start-Process -FilePath $env:GODOT -ArgumentList $env:RUN_ARGS -NoNewWindow -PassThru -RedirectStandardOutput 'sound_step_run.txt' -RedirectStandardError 'sound_step_err_run.txt'; if (-not $p.WaitForExit([int]$env:RUN_LIMIT * 1000)) { $p.Kill(); 'BP_TIMEOUT after ' + $env:RUN_LIMIT + ' s: ' + $env:RUN_ARGS } else { 'exit code ' + $p.ExitCode }" >> sound_check_run.txt 2>&1
type sound_step_run.txt >> sound_check_run.txt
type sound_step_err_run.txt >> sound_check_run.txt
exit /b 0
