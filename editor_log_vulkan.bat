@echo off
chcp 65001 >nul
rem 24.11: (Vulkan вместо D3D12 — проверка падения при выходе) редактор с записью всего вывода (и отчёта о падении: CrashHandlerException + обратная трасса) в файл
rem editor_log.txt рядом с этим bat. Работайте как обычно; после вылета пришлите «готово» - файл прочитаю сам.
set GODOT=%USERPROFILE%\Documents\ship-simulator\engine\bin\godot.windows.editor.x86_64.console.exe
if not exist "%GODOT%" (
  echo Не найден %GODOT% - поправьте путь в editor_log.bat
  pause
  exit /b 1
)
if exist "%~dp0editor_log.txt" move /y "%~dp0editor_log.txt" "%~dp0editor_log_prev.txt" >nul
echo Редактор запущен, вывод пишется в %~dp0editor_log.txt
"%GODOT%" --editor --path "%~dp0." --rendering-driver vulkan > "%~dp0editor_log.txt" 2>&1
echo Редактор закрылся, код выхода %ERRORLEVEL% >> "%~dp0editor_log.txt"
echo Редактор закрылся, код выхода %ERRORLEVEL%
pause
