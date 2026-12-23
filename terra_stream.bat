@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Опыт: пики главного потока подгрузки в тесте полёта 200 км при разном числе и приоритете потоков загрузки.
rem Четыре прогона теста test_flight_200km, около 75 с каждый. Журнал - terra_stream_run.txt.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
echo terra_stream %DATE% %TIME% > terra_stream_run.txt
call :one "" low
call :one 4 low
call :one 2 low
call :one 4 normal
findstr /C:"== run" /C:"loader threads" /C:"frames in" /C:"slow frames" /C:"FAIL" /C:"pass  test_flight" terra_stream_run.txt
pause
exit /b 0

:one
set TERRA_THREADS=%~1
set TERRA_THREAD_PRIORITY=%2
echo [%TIME%] threads "%~1" priority %2
echo == run threads "%~1" priority %2 >> terra_stream_run.txt
"%GODOT%" --headless --path . res://tests/terra/run.tscn -- --filter streamer.test_flight_200km >> terra_stream_run.txt 2>&1
exit /b 0
