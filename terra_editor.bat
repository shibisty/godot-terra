@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Редактор Godot со сценой рельефа demo\terra_scene.tscn (небо, солнце, узел TerraTerrain, мир user://terra_worlds/scene).
rem Выделите TerraTerrain - справа панель Terra. Кисть: ЛКМ - мазок, Ctrl - наоборот, Shift - сгладить,
rem Alt + клик - взять высоту, Ctrl + колесо - радиус, Shift + колесо - сила, Ctrl+Z - отмена, Ctrl+S - сохранить сцену и мир.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
"%GODOT%" -e --path . res://demo/terra_scene.tscn
