@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Кадры редактора шейдеров в папку shots: все 16 примеров (окно и отдельно просмотр), вкладка кода, узел картинки.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
echo shader_shots %DATE% %TIME% > shader_shots_run.txt
for %%e in (noise fire final finalTex normal bump custom tendrils rainGlass rainUmbrella psx psxPalette godotFire campfire campfireCycle splash) do call :shot %%e %%e "wait:1"
call :shot code custom "tab:code"
call :shot image normal "select:img"
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"BP_SHADER_ERROR" /C:"BP_SHOT" shader_shots_run.txt
pause
exit /b 0

:shot
set BP_EXAMPLE=%2
set BP_STEPS=%~3
set BP_SHOT=%~dp0shots\sh_%1.png
set BP_PREVIEW_SHOT=%~dp0shots\sh_%1_preview.png
"%GODOT%" --path . --resolution 1600x900 res://demo/shader_demo.tscn >> shader_shots_run.txt 2>&1
exit /b 0
