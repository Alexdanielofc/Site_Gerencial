@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "BASE_DIR=%~dp0"
cd /d "%BASE_DIR%"

echo ===================================================
echo           Site Gerencial - Sistema Portatil
echo ===================================================
echo.

REM 1. Verifica se ja foi inicializado
if not exist "data\mysql" (
    echo [PRIMEIRA EXECUCAO DETECTADA]
    echo O banco de dados ainda nao foi configurado.
    echo Iniciando configuracao automatica...
    echo.
    call "%BASE_DIR%primeira-execucao.bat"
    if %ERRORLEVEL% NEQ 0 (
        echo [ERRO] Falha na primeira execucao. Abortando inicializacao.
        pause
        exit /b %ERRORLEVEL%
    )
)

REM 2. Executa servicos via PowerShell estruturado
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%scripts\iniciar-servicos.ps1" -BaseDir "%BASE_DIR%"

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [ERRO] Ocorreu uma falha ao iniciar os servicos do Site Gerencial.
    echo.
    pause
    exit /b %ERRORLEVEL%
)

echo.
echo Pressione qualquer tecla ou use "parar.bat" para encerrar os servicos.
pause > nul
call "%BASE_DIR%parar.bat"
