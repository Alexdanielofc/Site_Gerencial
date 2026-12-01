@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "TOOLS_DIR=%~dp0"
if "%TOOLS_DIR:~-1%"=="\" set "TOOLS_DIR=%TOOLS_DIR:~0,-1%"
for %%I in ("%TOOLS_DIR%\..") do set "BASE_DIR=%%~fI"
cd /d "%BASE_DIR%"

echo ==========================================================
echo   RESTAURACAO DE EMERGENCIA DO BANCO DE DADOS
echo               Site Gerencial
echo ==========================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%\scripts\restaurar-cli.ps1" -BaseDir "%BASE_DIR%"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
