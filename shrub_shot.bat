@echo off
chcp 65001 >nul
setlocal
rem 12.11: кусты с ягодами крупно - слева сетка LOD 0, в середине сетка LOD 1, справа карточки ветвей (IM2).
rem Ищем куст, у которого вдали чёрные квадраты над листвой. Картинки - в %APPDATA%\Godot\app_userdata\terrain\shrub_shot.
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в shrub_shot.bat
  pause
  exit /b 1
)
for %%S in (bramble raspberry dogrose hawthorn elder blackthorn) do (
  for %%A in (0.4 0.7) do (
    echo == %%S, возраст %%A
    "%GODOT%" --rendering-driver vulkan --path "%~dp0." -s res://test/impostor_shot.gd -- mode=cards sp=%%S age=%%A bake_lod=1 season=0.6 px=350 out=user://shrub_shot/%%S_%%A
  )
)
echo Готово.
pause
