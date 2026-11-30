@echo off
setlocal enabledelayedexpansion
title Site Gerencial - Primeira Execucao

set "BASE_DIR=%~dp0"
if "%BASE_DIR:~-1%"=="\" set "BASE_DIR=%BASE_DIR:~0,-1%"
cd /d "%BASE_DIR%"

echo ==========================================================
echo   SITE GERENCIAL - CONFIGURACAO INICIAL DO SISTEMA
echo ==========================================================
echo.
echo Inicializando componentes portateis...
echo Por favor, aguarde alguns instantes.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%\scripts\bootstrap.ps1" -BaseDir "%BASE_DIR%"

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo ==========================================================
    echo [ERRO] Falha durante a primeira execucao do sistema.
    echo Consulte o arquivo de estado em storage\app\.bootstrap-state.json
    echo ==========================================================
    pause
    exit /b %ERRORLEVEL%
)

echo.
echo ==========================================================
echo [SUCESSO] O sistema foi configurado com sucesso!
echo Agora voce pode usar o arquivo "iniciar.bat" normalmente.
echo ==========================================================
echo.
pause
