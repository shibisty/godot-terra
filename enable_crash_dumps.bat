@echo off
chcp 65001 >nul
rem 24.11: Windows сохраняет дамп при падении редактора Godot (Windows Error Reporting, LocalDumps) в папку
rem %APPDATA%\Godot\app_userdata\terrain\dumps — по нему видно, в каком модуле падение (движок, terracore.dll,
rem драйвер). Нужны права администратора (ключ в HKLM). Отключить: disable_crash_dumps.bat.
net session >nul 2>&1
if errorlevel 1 (
  echo Запустите от имени администратора: правый клик - "Запуск от имени администратора".
  pause
  exit /b 1
)
set KEY=HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\godot.windows.editor.x86_64.exe
set DIR=%APPDATA%\Godot\app_userdata\terrain\dumps
if not exist "%DIR%" mkdir "%DIR%"
reg add "%KEY%" /v DumpFolder /t REG_EXPAND_SZ /d "%DIR%" /f
reg add "%KEY%" /v DumpType /t REG_DWORD /d 1 /f
reg add "%KEY%" /v DumpCount /t REG_DWORD /d 5 /f
echo Готово: дампы падений редактора - в %DIR%
pause
