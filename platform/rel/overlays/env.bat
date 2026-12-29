@echo off
rem Load Contexla persistent configuration before the release starts.
rem Override the config file path by setting CONTEXLA_CONFIG_FILE before calling this script.
rem Uses RELEASE_NODE to namespace config per installation on the same machine.
set "_node_name=%RELEASE_NODE%"
if not defined _node_name set "_node_name=contexla@127.0.0.1"
for /f "tokens=1 delims=@" %%a in ("%_node_name%") do set "_node_name=%%a"
set "CONTEXLA_CONFIG=%PROGRAMDATA%\Contexla\%_node_name%\.env.contexla"
if defined CONTEXLA_CONFIG_FILE set "CONTEXLA_CONFIG=%CONTEXLA_CONFIG_FILE%"
if exist "%CONTEXLA_CONFIG%" (
  for /f "usebackq eol=# tokens=1,* delims==" %%a in ("%CONTEXLA_CONFIG%") do (
    if not "%%a"=="" set "%%a=%%b"
  )
)
