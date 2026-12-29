@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
set "RELEASE_BIN=%SCRIPT_DIR%bin\contexla.bat"
set "CONTEXLA_CLI=1"

if "%1"=="" goto help
if /I "%1"=="config" goto cli
if /I "%1"=="upgrade" goto cli
if /I "%1"=="--help" goto help
if /I "%1"=="help" goto help
if /I "%1"=="--version" goto cli
if /I "%1"=="version" goto cli

echo Unknown command: %1
echo Run: contexla --help
exit /b 1

:cli
"%RELEASE_BIN%" eval "Contexla.Cli.main(System.argv())" -- %*
exit /b %ERRORLEVEL%

:help
"%RELEASE_BIN%" eval "Contexla.Cli.main([\"--help\"])"
exit /b %ERRORLEVEL%
