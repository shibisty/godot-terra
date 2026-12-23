@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
rem Кадры редактора материалов в папку shots: наборы примеров, наборы целей состояний, каналы, код.
set GODOT=%~dp0..\godot\mariner\bin\godot.windows.editor.x86_64.console.exe
if not exist shots mkdir shots
echo material_shots %DATE% %TIME% > material_shots_run.txt
call :shot road_clean mudRoad "Mud road" "preset:0"
call :shot road_dry mudRoad "Mud road" "preset:1"
call :shot road_wet mudRoad "Mud road" "preset:2"
call :shot road_puddles mudRoad "Mud road" "preset:3"
call :shot road_frozen mudRoad "Mud road" "preset:4"
call :shot road_snow mudRoad "Mud road" "preset:5"
call :shot road_side mudRoad "Mud road" "orbit:0.6/0.25/6"
call :shot mud mudRoad "Mud" ""
call :shot mud_albedo mudRoad "Mud" "view:albedo"
call :shot mud_normal mudRoad "Mud" "view:normal"
call :shot wet_state mudRoad "Wet" ""
call :shot code mudRoad "Mud road" "tab:code"
call :shot bark bark "Tree bark" "preset:0"
call :shot bark_wet bark "Tree bark" "preset:1"
call :shot bark_burnt bark "Tree bark" "preset:2"
call :shot bark_snow bark "Tree bark" "preset:7"
call :shot moss moss "Moss carpet" "preset:0"
call :shot moss_puddles moss "Moss carpet" "preset:3"
call :shot moss_snow moss "Moss carpet" "preset:5"
call :shot polished polished "Polished floor" ""
call :shot puddles puddles "Puddles in mud" ""
call :shot fur strands "Fur" ""
call :shot stems strands "Moss stems" ""
call :shot long strands "Long strands" ""
call :shot relief_flat mudRoad "Mud" "relief:0/0.06,orbit:0.3/0.35/1.2"
call :shot relief_pom mudRoad "Mud" "relief:3/0.06,orbit:0.3/0.35/1.2"
call :shot relief_deep mudRoad "Mud" "relief:3/0.3,orbit:0.3/0.35/2"
call :shot relief_road mudRoad "Mud road" "orbit:0.3/0.3/1.5"
call :shot relief_low_sun mudRoad "Mud road" "orbit:0.3/0.3/1.5,sun:140/12"
call :shot bark_close bark "Tree bark" "orbit:0/0.1/1.6"
call :shot maps mudRoad "Mud road" "preset:3,maps:1024"
call :shot prints mudRoad "Mud road" "stroke:boots/0.3;0.1/0.4;0.9,stroke:tyres/0.8;0.05/0.6;0.95,stroke:dig/0.5;0.5/0.52;0.5,orbit:0.3/0.6/5"
call :shot prints_close mudRoad "Mud road" "stroke:boots/0.45;0.35/0.5;0.65,stroke:dig/0.6;0.5/0.62;0.52,stroke:dig/0.6;0.5/0.62;0.52,orbit:0.4/0.5/1.6"
call :shot prints_snow mudRoad "Mud road" "preset:5,stroke:boots/0.45;0.35/0.5;0.65,orbit:0.4/0.5/1.6"
call :shot proj_uv mudRoad "Mud" "projection:uv,mesh:cube,sun:30/40,wait:0.5"
call :shot proj_tri mudRoad "Mud" "projection:triplanar,mesh:cube,sun:30/40,wait:0.5"
call :shot proj_bi mudRoad "Mud" "projection:biplanar,mesh:cube,sun:30/40,wait:0.5"
call :shot bark_prints bark "Tree bark" "stroke:dent/0.3;0.5/0.7;0.5,orbit:0/0.1/2.2"
call :shot export_road mudRoad "Mud road" "stroke:boots/0.3;0.1/0.4;0.9,stroke:dig/0.5;0.5/0.52;0.5,export:glb,export:obj"
findstr /C:"SCRIPT ERROR" /C:"Parse Error" /C:"SHADER ERROR" /C:"BP_SHADER_ERROR" /C:"BP_DIAG" /C:"BP_MAPS" /C:"BP_EXPORT" /C:"BP_IMPORT" /C:"BP_SHOT" material_shots_run.txt
pause
exit /b 0

:shot
set BP_PACK=%2
set BP_PROJECT=%~3
set BP_STEPS=%~4
set BP_SHOT=%~dp0shots\ma_%1.png
set BP_PREVIEW_SHOT=%~dp0shots\ma_%1_preview.png
set BP_BAKE_SHOT=%~dp0shots\ma_%1_bake.png
"%GODOT%" --path . --resolution 1600x900 res://demo/material_demo.tscn >> material_shots_run.txt 2>&1
exit /b 0
