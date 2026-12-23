@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Листы спрайтов частиц (Unity Particle Pack из веб-редактора) - локальная копия в assets\particles\textures.
rem В репозиторий они не попадают (.gitignore); без них листы рисуются мягкой точкой.
set SRC=C:\OSPanel6\home\web\shader-editor\particles-sytem\public\textures
if not exist "%SRC%" (
  echo Нет папки %SRC%
  pause
  exit /b 1
)
if not exist assets\particles\textures mkdir assets\particles\textures
copy /Y "%SRC%\*.png" assets\particles\textures\ >nul
dir /B assets\particles\textures\*.png
pause
