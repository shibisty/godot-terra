@echo off
chcp 65001 >nul
setlocal
rem переменные съёмки кадров не должны попасть в обычный запуск
for %%v in (BP_SHOT BP_PREVIEW_SHOT BP_STEPS BP_PACK BP_PROJECT BP_EXAMPLE BP_LANG) do set %%v=
cd /d "%~dp0"
rem Редактор материалов: проекты (материалы и состояния), примеры, граф, код, просмотр, состояния. Проекты - в user://materials.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . res://demo/material_demo.tscn > material_editor_run.txt 2>&1
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" material_editor_run.txt
