@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Объём рельефа Terra: вернуть тоннель к тому, что записано в сцене demo\terra_scene.tscn (куски объёма от 22.12 02:42).
rem Нужен, если в мире остались следы прежних проб (зубья, шторы у входа в тоннель): мир с объёмом сохраняется при
rem закрытии редактора, и объём читается из файла volume.bin в папке мира, а не из сцены.
rem Файл volume.bin не удаляется, а переименовывается в volume_old.bin - при следующем открытии сцены куски объёма
rem берутся из самой сцены. Высоты рельефа вокруг (тайлы мира) этот файл не трогает.
rem Запускать при закрытом редакторе. Пока сцена не пересохранена: после сохранения кусков в ней уже нет.
set W=%APPDATA%\Godot\app_userdata\Terra\terra_worlds\scene
echo terra_volume_reset %DATE% %TIME% > terra_volume_reset_run.txt
echo world %W% >> terra_volume_reset_run.txt
if not exist "%W%\volume.bin" (
  echo Файла volume.bin нет - объём и так берётся из сцены. Ничего не изменено.
  echo no volume.bin >> terra_volume_reset_run.txt
  pause
  exit /b 0
)
findstr /B /C:"base = PackedFloat32Array" demo\terra_scene.tscn >nul
if errorlevel 1 (
  echo В сцене demo\terra_scene.tscn кусков объёма уже нет - сброс убрал бы тоннель совсем. Ничего не изменено.
  echo no pieces in the scene >> terra_volume_reset_run.txt
  pause
  exit /b 0
)
dir "%W%\volume*.bin" >> terra_volume_reset_run.txt 2>&1
move /Y "%W%\volume.bin" "%W%\volume_old.bin" >> terra_volume_reset_run.txt 2>&1
if exist "%W%\volume.bin" (
  echo Не удалось переименовать volume.bin - закройте редактор и запустите ещё раз.
  echo move failed >> terra_volume_reset_run.txt
) else (
  echo Готово: volume.bin переименован в volume_old.bin. При открытии сцены тоннель будет таким, как записан в сцене.
  echo moved >> terra_volume_reset_run.txt
)
pause
