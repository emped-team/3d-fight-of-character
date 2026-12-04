@echo off
setlocal
for %%I in ("%~dp0.") do set "PROJ_DIR=%%~fI"
set "GODOT_EXE=%LOCALAPPDATA%\Programs\Godot\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT_EXE%" set "GODOT_EXE=%LOCALAPPDATA%\Programs\Godot\Godot_v4.7.2-stable_win64_console.exe"
if not exist "%GODOT_EXE%" (
  echo [ERROR] Godot 4.7.2 executable not found in %LOCALAPPDATA%\Programs\Godot\
  pause
  exit /b 1
)
pushd "%PROJ_DIR%"
start "" "%GODOT_EXE%" --path "%PROJ_DIR%" --rendering-method forward_plus
popd
endlocal
