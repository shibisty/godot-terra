@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Архив Terra перед перезапуском на Godot 4.8 (18.12.2026).
rem 1) коммит остатка в main  2) ветка old и метка  3) push  4) полная копия папки рядом, только для чтения.
rem Ничего не удаляет. Повторный запуск остановится на шаге, который уже сделан.
set TAG=terra-old-2026-12-18
set COPY=%~dp0..\terrain-old
set LOG=%~dp0archive_old_run.txt
echo archive_old %DATE% %TIME% > "%LOG%"

if exist "%COPY%" (
  echo СТОП: папка %COPY% уже есть.
  echo STOP copy exists >> "%LOG%"
  goto fail
)
git rev-parse --verify --quiet refs/heads/old >nul
if not errorlevel 1 (
  echo СТОП: ветка old уже есть.
  echo STOP branch old exists >> "%LOG%"
  goto fail
)

echo === 1. Коммит остатка в main
git add -A
if errorlevel 1 goto fail
git diff --cached --quiet
if errorlevel 1 (
  git commit -m "Terra before the restart on Godot 4.8: the last state of the 4.7 line"
  if errorlevel 1 goto fail
)

echo === 2. Ветка old и метка %TAG%
git branch old
if errorlevel 1 goto fail
git tag -a %TAG% -m "Terra before the restart on Godot 4.8"
if errorlevel 1 goto fail

echo === 3. Push main, old, метка
git push origin main old %TAG%
if errorlevel 1 goto fail
git rev-parse HEAD >> "%LOG%"
git ls-remote origin refs/heads/old refs/tags/%TAG% >> "%LOG%"

echo === 4. Полная копия в %COPY% (без .godot), только для чтения
robocopy "%~dp0." "%COPY%" /E /XD .godot /R:1 /W:1 /NFL /NDL /NP >> "%LOG%"
if errorlevel 8 goto fail
attrib +R "%COPY%\*" /S /D
echo COPY OK >> "%LOG%"
git status -sb >> "%LOG%"
echo DONE >> "%LOG%"
echo.
echo ГОТОВО. Ветка old и метка %TAG% на GitHub, копия в %COPY%.
pause
exit /b 0

:fail
echo FAIL >> "%LOG%"
echo.
echo ОШИБКА - смотри сообщения выше. Ничего не удалено.
pause
exit /b 1
