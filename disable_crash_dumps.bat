@echo off
chcp 65001 >nul
rem 24.11: убрать запись дампов падений редактора (см. enable_crash_dumps.bat). Нужны права администратора.
reg delete "HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\godot.windows.editor.x86_64.exe" /f
pause
