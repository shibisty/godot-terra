@echo off
chcp 65001 >nul
setlocal
rem переменные проверок и кадров не должны попасть в обычный запуск
for %%v in (BP_SHOT BP_STEPS BP_EXAMPLE BP_PLAY BP_PUMP BP_RENDER BP_QUIT BP_LANG) do set %%v=
cd /d "%~dp0"
rem Редактор звуковых графов: примеры, панель погоды и состояний, карта ударов и спектр, граф, программа.
rem Проект - в user://sound/project.json. Нужна нативная библиотека: particles_native.bat (пересобрать после R6).
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . res://demo/sound_demo.tscn > sound_editor_run.txt 2>&1
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" sound_editor_run.txt
