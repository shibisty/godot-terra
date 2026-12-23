@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Проверка в Godot (Vulkan, Forward+): каждый набор примеров, пример и узел семейства material (и вариант запекания)
rem компилируется без ошибок. Около 2900 шейдеров в 8 частях, каждая - своим процессом (в одном процессе драйвер
rem исчерпывал память). Итог - строки MATERIALS по частям в material_check_run.txt.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
echo material_check %DATE% %TIME% > material_check_run.txt
for /L %%i in (0,1,7) do "%GODOT%" --path . --rendering-driver vulkan -s tests/gpu/check_materials.gd -- part=%%i/8 >> material_check_run.txt 2>&1
findstr /B /C:"FAIL" /C:"probe" /C:"part " /C:"MATERIALS" material_check_run.txt
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"out of memory" material_check_run.txt
pause
