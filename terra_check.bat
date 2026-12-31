@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Проверка рельефа Terra (T1): старые тесты ядра (кодек, CDLOD, коллизия, начало координат, хранилище, стример,
rem мир, генератор, остров, DEM, кисти), проверка плагина в редакторе (мазок кистью, отмена, повтор, сохранение -
rem строки TERRA_EDITOR_*, свой мир user://terra_worlds/editor_selftest), затем кадры стенда в папку shots и бросок
rem шара и ящика на землю, глыба с тоннелем (объём V3). Эрозия на видеокарте проверяется с окном: тесты gpu_ (вода, горы по стоку, дюны) и второй прогон проверки
rem редактора с окном (окно редактора откроется и закроется само).
rem Перед первым запуском пересоберите библиотеку: particles_native.bat (теперь в ней и ядро рельефа TerraCore).
rem Миры стенда создаются в папке данных проекта (user://terra_worlds), в репозиторий не попадают.
rem Запуски ограничены по времени: если процесс не вышел, он закрывается и в журнале пишется BP_TIMEOUT.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
rem кадры - не ресурсы игры: редактору их импортировать незачем (30.12: импорт завис на кадрах из shots)
if not exist shots\.gdignore type nul > shots\.gdignore
echo terra_check %DATE% %TIME% > terra_check_run.txt
echo [%TIME%] import
echo == [%TIME%] import >> terra_check_run.txt
call :run 600 "--headless --path . --import"
echo [%TIME%] tests
echo == [%TIME%] tests >> terra_check_run.txt
call :run 900 "--headless --path . res://tests/terra/run.tscn"
echo [%TIME%] gpu
echo == [%TIME%] gpu >> terra_check_run.txt
call :run 300 "--path . --resolution 640x480 res://tests/terra/run.tscn -- --filter gpu_"
echo [%TIME%] editor
echo == [%TIME%] editor >> terra_check_run.txt
set TERRA_SELFTEST=1
call :run 300 "-e --headless --path . res://demo/terra_scene.tscn"
echo [%TIME%] editor gpu
echo == [%TIME%] editor gpu >> terra_check_run.txt
call :run 400 "-e --path . res://demo/terra_scene.tscn"
set TERRA_SELFTEST=
echo [%TIME%] blueprints editor
echo == [%TIME%] blueprints editor >> terra_check_run.txt
set BP_EDITOR_SELFTEST=1
call :run 300 "-e --headless --path . res://demo/terra_scene.tscn"
set BP_EDITOR_SELFTEST=
echo [%TIME%] shots
echo == [%TIME%] shots >> terra_check_run.txt
call :shot terra_plain "TERRA_ALT=300" "TERRA_LOOK=-12,0"
call :shot terra_lod "TERRA_ALT=1500" "TERRA_LOOK=-35,0" "TERRA_LOD=1"
call :shot terra_slope "TERRA_ALT=1200" "TERRA_LOOK=-30,45" "TERRA_FIELD=slope" "TERRA_FIELD_LEVEL=4"
call :shot terra_ground "TERRA_ALT=40" "TERRA_LOOK=-8,120" "TERRA_DROP=1"
call :shot terra_island "TERRA_ISLAND=1" "TERRA_ALT=2500" "TERRA_LOOK=-25,-135"
call :shot terra_volume "TERRA_ALT=40" "TERRA_VOLUME=1"
call :shot terra_tunnel "TERRA_ALT=40" "TERRA_VOLUME=1" "TERRA_VOLUME_VIEW=mouth" "TERRA_LAYER=1"
call :shot terra_tunnel_inside "TERRA_ALT=40" "TERRA_VOLUME=1" "TERRA_VOLUME_VIEW=inside" "TERRA_LAYER=1"
call :shot terra_rain "TERRA_ALT=2" "TERRA_STATE=1,0.8,1,0" "TERRA_LAYER=1"
call :shot terra_snow "TERRA_ALT=40" "TERRA_VOLUME=1" "TERRA_STATE=0,0,0,0.6" "TERRA_LAYER=1"
call :shot terra_rules "TERRA_ALT=60" "TERRA_LOOK=-15,120" "TERRA_RULES=1"
call :shot terra_volume_cut "TERRA_ALT=40" "TERRA_VOLUME=2"
call :shot terra_volume_smooth "TERRA_ALT=40" "TERRA_VOLUME=3"
rem погода (addons/terra_weather): апрель на острове - снег сошёл внизу и лежит на горе; свои состояния мха - сухо, снег;
rem общие - мороз и лёд на лужах; ниже уровня моря снега нет
call :shot weather_april "TERRA_ISLAND=1" "TERRA_ALT=700" "TERRA_LOOK=-8,-135" "TERRA_LAYER=1" "TERRA_WEATHER=climate,105,12"
call :shot weather_january "TERRA_ALT=2" "TERRA_LOOK=-25,0" "TERRA_RULES=1" "TERRA_WEATHER=climate,15,12"
call :shot weather_moss_dry "TERRA_ALT=2" "TERRA_LOOK=-35,0" "TERRA_RULES=1" "TERRA_STATE=0,0,0,0,0,1"
call :shot weather_moss_snow "TERRA_ALT=2" "TERRA_LOOK=-25,0" "TERRA_RULES=1" "TERRA_STATE=0,0,0,0.5,0,0"
call :shot weather_frost "TERRA_ALT=2" "TERRA_LOOK=-25,0" "TERRA_LAYER=1" "TERRA_STATE=0.6,0.7,0,0,1,0"
call :shot weather_sea "TERRA_ALT=25" "TERRA_LOOK=-25,0" "TERRA_LAYER=1" "TERRA_STATE=0,0,0,1,0,0" "TERRA_SEA=30"
rem океан (addons/terra_water): остров и море вокруг, стенд demo/ocean_demo.tscn
set TERRA_STAND=ocean_demo
call :shot ocean_shore "TERRA_OCEAN_VIEW=shore"
call :shot ocean_beach "TERRA_OCEAN_VIEW=beach"
call :shot ocean_under "TERRA_OCEAN_VIEW=under"
call :shot ocean_high "TERRA_OCEAN_VIEW=high"
call :shot ocean_storm "TERRA_OCEAN_VIEW=sea" "TERRA_OCEAN_BF=10"
call :shot ocean_tube "TERRA_OCEAN_VIEW=tube" "TERRA_OCEAN_BF=4"
call :shot ocean_rogue "TERRA_OCEAN_VIEW=rogue" "TERRA_OCEAN_BF=8"
set TERRA_STAND=
echo == [%TIME%] end >> terra_check_run.txt
echo [%TIME%] end
findstr /C:"passed" /C:"FAIL" /C:"gpu vs cpu" /C:"brush:" /C:"area:" /C:"layers:" /C:"rules:" /C:"layer maps" terra_check_run.txt
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"TERRA_" /C:"BP_EDITOR_RESULT" /C:"BP_EDITOR_CHECK FAIL" /C:"Terra demo" /C:"Ocean demo" /C:"Terra: plugin" /C:"BP_TIMEOUT" /C:"exit code" /C:"== [" terra_check_run.txt
pause
exit /b 0

rem кадр стенда: имя файла, затем до пяти переменных окружения ИМЯ=значение
:shot
set TERRA_ALT=
set TERRA_LOOK=
set TERRA_LOD=
set TERRA_FIELD=
set TERRA_FIELD_LEVEL=
set TERRA_DROP=
set TERRA_ISLAND=
set TERRA_START=
set TERRA_WORLD=
set TERRA_VOLUME=
set TERRA_VOLUME_VIEW=
set TERRA_STATE=
set TERRA_WEATHER=
set TERRA_SEA=
set TERRA_LAYER=
set TERRA_RULES=
set TERRA_OCEAN_VIEW=
set TERRA_OCEAN_BF=
if not "%~2"=="" set "%~2"
if not "%~3"=="" set "%~3"
if not "%~4"=="" set "%~4"
if not "%~5"=="" set "%~5"
if not "%~6"=="" set "%~6"
set TERRA_SHOT=%~dp0shots\%1.png
echo == shot %1 >> terra_check_run.txt
if "%TERRA_STAND%"=="" set TERRA_STAND=terra_demo
call :run 300 "--path . --resolution 1600x900 res://demo/%TERRA_STAND%.tscn"
set TERRA_SHOT=
exit /b 0

rem запуск Godot с пределом времени, секунды - первый аргумент, аргументы Godot - второй
:run
set RUN_ARGS=%~2
set RUN_LIMIT=%1
powershell -NoProfile -Command "[Console]::OutputEncoding = [Text.Encoding]::UTF8; $p = Start-Process -FilePath $env:GODOT -ArgumentList $env:RUN_ARGS -NoNewWindow -PassThru -RedirectStandardOutput 'terra_step_run.txt' -RedirectStandardError 'terra_step_err_run.txt'; $null = $p.Handle; if (-not $p.WaitForExit([int]$env:RUN_LIMIT * 1000)) { $p.Kill(); 'BP_TIMEOUT after ' + $env:RUN_LIMIT + ' s: ' + $env:RUN_ARGS } else { 'exit code ' + $p.ExitCode }" >> terra_check_run.txt 2>&1
type terra_step_run.txt >> terra_check_run.txt
type terra_step_err_run.txt >> terra_check_run.txt
exit /b 0
