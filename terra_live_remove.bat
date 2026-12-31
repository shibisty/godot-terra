@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Убрать файлы живого слоя: его заменил каскад запечённых карт (T5, M3).
rem Без этого они мешают: ссылаются на функции, которых уже нет, и дают ошибки в журнале.
for %%F in (addons\terra\runtime\terra_layer_live.gd addons\terra\runtime\terra_layer_live.gd.uid tests\terra\unit\test_gpu_live.gd tests\terra\unit\test_gpu_live.gd.uid tests\terra\live_cost.gd tests\terra\live_cost.gd.uid terra_live_cost.bat) do if exist "%%F" (
  del "%%F"
  call echo удалён %%F
)
echo Готово.
pause
exit /b 0
