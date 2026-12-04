@echo off
chcp 65001 >nul
set "GODOT_EXE=%LOCALAPPDATA%\Programs\Godot\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT_EXE%" (
  echo [ERROR] Godot 4.7.2 실행 파일을 찾을 수 없습니다: %GODOT_EXE%
  pause
  exit /b 1
)
start "" "%GODOT_EXE%" --path "%~dp0" --rendering-method forward_plus
