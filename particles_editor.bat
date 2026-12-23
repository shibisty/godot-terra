@echo off
chcp 65001 >nul
setlocal
rem переменные съёмки кадров не должны попасть в обычный запуск
for %%v in (BP_SHOT BP_PREVIEW_SHOT BP_STEPS BP_PRESET BP_SEED BP_SIM BP_VIEW_ONLY BP_LANG) do set %%v=
cd /d "%~dp0"
rem Редактор систем частиц: пресеты, эмиттеры, граф, код GDScript, просмотр. Проект - в user://particles/project.json.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . res://demo/particles_demo.tscn > particles_editor_run.txt 2>&1
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" particles_editor_run.txt
