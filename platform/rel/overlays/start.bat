@echo off
set "SCRIPT_DIR=%~dp0"
rem Load persistent configuration before starting the platform
if exist "%SCRIPT_DIR%env.bat" call "%SCRIPT_DIR%env.bat"
set PHX_SERVER=true
"%SCRIPT_DIR%bin\contexla.bat" start
