@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Кадры редактора частиц в папку shots: пресеты (семя 12345, N шагов 1/60 с на паузе), код, граф.
rem В журнале BP_SIM - время симуляции шагов на этом ПК.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
echo particles_shots %DATE% %TIME% > particles_shots_run.txt
call :shot campfire campfire 120 ""
call :shot sparks sparks 90 ""
call :shot flamethrower flamethrower 120 ""
call :shot waterfall waterfall 120 ""
call :shot rain rain 120 ""
call :shot rocket rocket 150 ""
call :shot drop_splash drop-splash 100 ""
call :shot torch torch 120 ""
call :shot candle candle 120 ""
call :shot rain_water rain-water 120 ""
call :shot galaxy galaxy 120 ""
call :shot sph_fountain sph-fountain 120 ""
call :shot sph_fire sph-fire 60 ""
call :shot sph_explosion sph-explosion 60 ""
call :shot sph_dam sph-dam 60 ""
call :shot code campfire 30 "tab:code"
call :shot graph_drop drop-splash 30 "select:Корона,fit"
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"BP_ERROR" /C:"BP_DIAG" /C:"BP_SIM" /C:"BP_SHOT" particles_shots_run.txt
pause
exit /b 0

:shot
set BP_PRESET=%2
set BP_SIM=%3
set BP_STEPS=%~4
set BP_SEED=12345
set BP_SHOT=%~dp0shots\ps_%1.png
set BP_PREVIEW_SHOT=%~dp0shots\ps_%1_view.png
echo == %1 >> particles_shots_run.txt
"%GODOT%" --path . --resolution 1600x900 res://demo/particles_demo.tscn >> particles_shots_run.txt 2>&1
exit /b 0
