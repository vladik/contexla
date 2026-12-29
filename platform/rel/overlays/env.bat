@echo off
rem Load Contexla persistent configuration before the release starts.
rem Override the config file path by setting CONTEXLA_CONFIG_FILE before calling this script.
set "CONTEXLA_CONFIG=%PROGRAMDATA%\Contexla\.env.contexla"
if defined CONTEXLA_CONFIG_FILE set "CONTEXLA_CONFIG=%CONTEXLA_CONFIG_FILE%"
if exist "%CONTEXLA_CONFIG%" (
  for /f "usebackq eol=# tokens=1,* delims==" %%a in ("%CONTEXLA_CONFIG%") do (
    if not "%%a"=="" set "%%a=%%b"
  )
)
