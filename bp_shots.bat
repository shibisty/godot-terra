@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Кадры стенда редактора графов в папку shots: разные состояния панели, поиск, проблемы, только просмотр.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
set BP_FRESH=1
echo bp_shots %DATE% %TIME% > bp_shots_run.txt
call :shot base ""
call :shot node "select:mul"
call :shot many "many"
call :shot link "link"
call :shot comment "comment"
call :shot search "search"
call :shot wire "wire_search"
call :shot json "tab:json"
call :shot problems "problems"
set BP_READONLY=1
call :shot readonly "select:mul"
set BP_READONLY=
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"BP_SHOT" bp_shots_run.txt
pause
exit /b 0

:shot
set BP_SHOT=%~dp0shots\bp_%1.png
set BP_STEPS=%~2
"%GODOT%" --path . --resolution 1600x900 res://demo/bp_demo.tscn >> bp_shots_run.txt 2>&1
exit /b 0
