@echo off
chcp 65001 >nul
rem 24.11: замер кистей в сцене стенда (stand/menu.tscn: лес, океан, куски); 23.11: замер кистей в редакторе (рельеф, штамп, объём) — test/brush_profile.gd. Сцена test/ux_scene.tscn, мир не
rem сохраняется. Отчёт: %APPDATA%\Godot\app_userdata\terrain\brush_profile.txt. Закройте редактор перед запуском.
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в brush_bench.bat
  pause
  exit /b 1
)
set TERRA_BRUSHPROF=1
set TERRA_BRUSHPROF_SCENE=res://stand/menu.tscn
"%GODOT%" --editor --path "%~dp0." --resolution 1920x1080
set TERRA_BRUSHPROF=
type "%APPDATA%\Godot\app_userdata\terrain\brush_profile.txt"
pause
