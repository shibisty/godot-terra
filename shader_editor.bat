@echo off
chcp 65001 >nul
setlocal
rem переменные съёмки кадров (BP_SHOT и другие) не должны попасть в обычный запуск
for %%v in (BP_SHOT BP_PREVIEW_SHOT BP_STEPS BP_EXAMPLE BP_READONLY BP_FRESH BP_LANG) do set %%v=
cd /d "%~dp0"
rem Редактор шейдеров (семейство shader): граф, код, просмотр, примеры. Графы - в user://shaders.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . res://demo/shader_demo.tscn > shader_editor_run.txt 2>&1
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" shader_editor_run.txt
