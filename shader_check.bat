@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Проверка в Godot (Vulkan, Forward+): каждый пример и каждый узел семейства shader компилируется без ошибок.
rem Около 700 шейдеров, несколько минут. Итог - строка SHADERS в shader_check_run.txt.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" --path . --rendering-driver vulkan -s tests/gpu/check_shaders.gd > shader_check_run.txt 2>&1
findstr /B /C:"FAIL" /C:"SHADERS" /C:"probe" shader_check_run.txt
findstr /C:"SCRIPT ERROR" /C:"Parse Error" shader_check_run.txt
pause
