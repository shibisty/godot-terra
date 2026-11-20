@echo off
chcp 65001 >nul
setlocal
rem 13.11: замер роста видеобуферов в RT-пути (RT-тени, DDGI): камера ходит туда-обратно между двумя местами, 4 фазы
rem (как было / reuse / без RT-леса / без RT-леса и прокси рельефа). Около 10 минут. Итог - в консоли и в
rem %APPDATA%\Godot\app_userdata\terrain\shots\rtleak_<время>.txt. Настройки стенда не меняются.
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в rt_leak.bat
  pause
  exit /b 1
)
tasklist /FI "IMAGENAME eq godot*" 2>nul | find /I "godot" >nul
if errorlevel 1 (
  "%GODOT%" --headless --path "%~dp0." --import
)
"%GODOT%" --rendering-driver vulkan --path "%~dp0." -s res://test/rt_leak.gd
pause
