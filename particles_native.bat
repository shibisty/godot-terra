@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Нативная часть частиц (GDExtension terra_particles: SPH и шаг физики на C++).
rem Нужны git, Python со scons и Visual Studio (C++) - то же, чем собирается Mariner.
rem Первая сборка дольше (godot-cpp ~10 минут), потом - секунды. Результат: addons\blueprints\particles\native\bin.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
set CPP_COMMIT=7d69bf214ce5f4bd2a75ce9047f606bdd536e679
echo particles_native %DATE% %TIME% > particles_native_run.txt
if not exist native\godot-cpp (
  git clone https://github.com/godotengine/godot-cpp native\godot-cpp >> particles_native_run.txt 2>&1
  git -C native\godot-cpp checkout %CPP_COMMIT% >> particles_native_run.txt 2>&1
)
rem scons - как в mariner\build_windows.bat: модуль Python, при отсутствии ставится pip
python -m SCons --version >> particles_native_run.txt 2>&1 || (
  echo SCons не найден - ставлю через pip...
  python -m pip install scons >> particles_native_run.txt 2>&1
)
rem API именно этого движка (Mariner)
pushd native
"%GODOT%" --headless --dump-extension-api >> ..\particles_native_run.txt 2>&1
python -m SCons platform=windows target=template_debug godot_cpp=godot-cpp custom_api_file=extension_api.json -j%NUMBER_OF_PROCESSORS% >> ..\particles_native_run.txt 2>&1
set RC=%ERRORLEVEL%
popd
dir /B addons\blueprints\particles\native\bin\*.dll
if not "%RC%"=="0" (
  echo Сборка не удалась, код %RC%. Последние строки журнала:
  powershell -NoProfile -Command "Get-Content particles_native_run.txt -Tail 25"
)
pause
