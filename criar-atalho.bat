@echo off
setlocal EnableExtensions
chcp 65001 > nul
set "BASE_DIR=%~dp0"
if "%BASE_DIR:~-1%"=="\" set "BASE_DIR=%BASE_DIR:~0,-1%"
cd /d "%BASE_DIR%"

echo ===================================================
echo          Criar Atalho na Area de Trabalho
echo                  Site Gerencial
echo ===================================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%\scripts\criar-atalho.ps1" -DestinationDir "%~1" -ProjectDir "%BASE_DIR%"
set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
    echo.
    echo [ERRO] Ocorreu uma falha ao criar o atalho.
)

echo.
pause
exit /b %EXIT_CODE%
