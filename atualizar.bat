@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "BASE_DIR=%~dp0"
if "%BASE_DIR:~-1%"=="\" set "BASE_DIR=%BASE_DIR:~0,-1%"
cd /d "%BASE_DIR%"

echo ==========================================================
echo        SITE GERENCIAL - ATUALIZACAO DO SISTEMA
echo ==========================================================
echo.
set /p "UPDATE_ZIP=Informe o caminho do arquivo ZIP da atualizacao: "

if not exist "!UPDATE_ZIP!" (
    echo [ERRO] O arquivo informado nao existe: "!UPDATE_ZIP!"
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%\scripts\atualizar.ps1" -UpdateZip "!UPDATE_ZIP!" -BaseDir "%BASE_DIR%"

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [ERRO] Falha ao aplicar atualizacao.
    pause
    exit /b %ERRORLEVEL%
)

echo.
pause
