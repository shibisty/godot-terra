@echo off
chcp 65001 >nul
setlocal
rem 24.11: опыт "просвет листвы" (TERRA_LEAF_SSS в terra_plant_leaf.gdshader), проверка по частям: берёза по солнцу и
rem против солнца, крона целиком. 0 - без просвета; t1..t4 - просвет от слабого к сильному (подбор силы и глубины).
rem усиленный; b - только свет сквозь крону, усиленный (видно, работает ли каждая часть на этой сборке).
rem d1 - лепесток пурпурным, d2 - BACKLIGHT 0, d3 - BACKLIGHT x10 (проверка, что просвет вообще доходит до света).
rem Снимки: %APPDATA%\Godot\app_userdata\terrain\leaf_sss
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в leaf_sss_shot.bat
  pause
  exit /b 1
)
set OUT=%APPDATA%\Godot\app_userdata\terrain\leaf_sss
if not exist "%OUT%" mkdir "%OUT%"
del /q "%OUT%\*.png" 2>nul
del /q "%OUT%\log.txt" 2>nul
call :shot 0 0 "" ""
call :shot t1 1 "0.3,6.0,2.0" "1.0,8.0,0.25"
call :shot t2 1 "0.3,6.0,2.0" "2.0,20.0,0.5"
call :shot t3 1 "0.3,4.0,4.0" "3.0,40.0,0.5"
call :shot t4 1 "0.3,4.0,4.0" "4.0,40.0,1.0"
echo Готово.
pause
exit /b 0

:shot
set LEAF_SSS=%2
set LEAF_SSS_A=%~3
set LEAF_SSS_B=%~4
echo == вариант %1
for %%B in (front back) do (
  set LEAF_DIST=14
  set LEAF_X=0
  "%GODOT%" --rendering-driver vulkan --resolution 1280x720 --path "%~dp0." -s res://test/plant_leaf_shot.gd -- birch user://leaf_sss/birch_%%B_far_%1.png %%B >> "%OUT%\log.txt" 2>&1
)
exit /b 0
