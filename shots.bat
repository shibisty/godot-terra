@echo off
chcp 65001 >nul
setlocal
rem Снимки стенда для разбора в чате (12.11): shots.bat [набор] - по умолчанию cover.
rem Наборы - в test/stand_shots.gd (SETS): cover - покров у земли (щебень, подушки мха, кочки) в разных поясах флоры,
rem sky - небо: солнце и луна днём и ночью, лунный свет, облака, Персеиды, ярусы облаков; views - три вида замера; break - излом дерева ЛКМ; fire - поджог СКМ днём и ночью; wet - мокрость и снег движка на поляне и под навесом; aa / aa_off - край листвы движка (AA1) и прежний порог; aa_fsr3 / aa_dlaa - тот же край с FSR 3.1 и с DLAA; forest - лес по референсам: против солнца, по солнцу, опушка, вдаль, кора и мох вблизи; light_dbg - ствол без части света (FL1, DDGI, GTAO); ground - земля в лесу: пятна солнца, тени, основание. Кадры и index.txt - в %APPDATA%\Godot\app_userdata\terrain\shots\<набор>_<время>.
set SET=%1
if "%SET%"=="" set SET=cover
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в shots.bat
  pause
  exit /b 1
)
tasklist /FI "IMAGENAME eq godot*" 2>nul | find /I "godot" >nul
if errorlevel 1 (
  "%GODOT%" --headless --path "%~dp0." --import
)
rem 19.11: наборы soil_perf* - время GPU по проходам: движок ставит метки времени только с ключом --gpu-profile
set PROF=
if /I "%SET:~0,9%"=="soil_perf" set PROF=--gpu-profile
"%GODOT%" --rendering-driver vulkan %PROF% --path "%~dp0." -s res://test/stand_shots.gd -- %SET%
echo Готово: снимки в %APPDATA%\Godot\app_userdata\terrain\shots
pause
