@echo off
chcp 65001 >nul
setlocal
rem переменные съёмки кадров (BP_SHOT и другие) не должны попасть в обычный запуск
for %%v in (BP_SHOT BP_PREVIEW_SHOT BP_STEPS BP_EXAMPLE BP_READONLY BP_FRESH BP_LANG) do set %%v=
cd /d "%~dp0"
rem Стенд редактора графов с демонстрационным семейством calc. Граф сохраняется в user://bp_demo.json.
rem bp_demo.bat fresh - начать с примера заново.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if "%1"=="fresh" set BP_FRESH=1
"%GODOT%" --path . res://demo/bp_demo.tscn > bp_demo_run.txt 2>&1
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" bp_demo_run.txt
