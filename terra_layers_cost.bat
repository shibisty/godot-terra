@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Цена слоёв материалов (T5): основная карта, каскад с одним и двумя наборами деталей, стена тоннеля.
rem Замеры идут внутри одного прогона, несколько минут (вначале один раз пекутся карты двух слоёв).
rem На время замера закройте 3D-редактор и другие программы, занимающие видеокарту.
rem Журнал - terra_layers_cost_run.txt, кадры - shots\layers_*.png. Мир и карты - в папке данных user://.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
if not exist shots\.gdignore type nul > shots\.gdignore
echo terra_layers_cost %DATE% %TIME% > terra_layers_cost_run.txt
echo [%TIME%] measuring
"%GODOT%" --path . --resolution 640x480 -s res://tests/terra/layers_cost.gd >> terra_layers_cost_run.txt 2>&1
echo == exit code %ERRORLEVEL% >> terra_layers_cost_run.txt
echo [%TIME%] end
findstr /C:"LAYERS_COST" /C:"SCRIPT ERROR" /C:"SHADER ERROR" /C:"exit code" terra_layers_cost_run.txt
pause
exit /b 0
