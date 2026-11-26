@echo off
chcp 65001 >nul
setlocal
rem 25.11: покрытие кронами сверху (test/cover_probe.gd): по правилам и по кадрам строго сверху - сетки / импостеры / воксели / прореженные воксели; снимки с высоты 60 м над поясами.
rem Около 5-8 минут после загрузки леса. Вывод - cover_probe_out.txt рядом, отчёт и снимки: %APPDATA%\Godot\app_userdata\terrain\cover_probe
rem Закройте редактор Godot - он делит видеокарту.
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в cover_probe.bat
  pause
  exit /b 1
)
tasklist /FI "IMAGENAME eq godot*" 2>nul | find /I "godot" >nul
if errorlevel 1 (
  "%GODOT%" --headless --path "%~dp0." --import
) else (
  echo Открыт Godot ^(редактор или игра^): импорт пропущен - его делает открытый редактор.
  echo Для честного замера закройте редактор: он делит видеокарту. Продолжить - любая клавиша.
  pause >nul
)
echo == замер идёт (окно стенда откроется; вывод - в cover_probe_out.txt)
"%GODOT%" --rendering-driver vulkan --path "%~dp0." -s res://test/cover_probe.gd > "%~dp0cover_probe_out.txt" 2>&1
echo код выхода %ERRORLEVEL% >> "%~dp0cover_probe_out.txt"
echo Готово.
pause
