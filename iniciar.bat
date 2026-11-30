@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "BASE_DIR=%~dp0"
if "%BASE_DIR:~-1%"=="\" set "BASE_DIR=%BASE_DIR:~0,-1%"
cd /d "%BASE_DIR%"

echo ===================================================
echo           Site Gerencial - Sistema Portatil
echo ===================================================
echo.

REM 1. Verifica se o sistema foi provisionado e esta com status READY
set "NEED_BOOTSTRAP=1"
if exist "data\mysql" (
    if exist "storage\app\.bootstrap-state.json" (
        findstr /i /c:"\"state\": \"READY\"" "storage\app\.bootstrap-state.json" >nul 2>&1
        if !ERRORLEVEL! EQU 0 (
            if exist ".env" (
                set "NEED_BOOTSTRAP=0"
            )
        )
    )
)

if "%NEED_BOOTSTRAP%"=="1" (
    echo [CONFIGURACAO INICIAL NECESSARIA]
    echo O banco de dados ou configuracoes locais ainda nao foram concluidos.
    echo Iniciando configuracao automatica...
    echo.
    call "%BASE_DIR%\primeira-execucao.bat"
    if !ERRORLEVEL! NEQ 0 (
        echo [ERRO] Falha na primeira execucao. Abortando inicializacao.
        pause
        exit /b !ERRORLEVEL!
    )
)

REM 2. Executa servicos via PowerShell estruturado
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%\scripts\iniciar-servicos.ps1" -BaseDir "%BASE_DIR%"

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [ERRO] Ocorreu uma falha ao iniciar os servicos do Site Gerencial.
    echo.
    pause
    exit /b %ERRORLEVEL%
)

echo.
echo ===================================================
echo   O Site Gerencial esta ativo no seu navegador!
echo   - Para reabrir a tela, basta clicar no atalho novamente.
echo   - Para DESLIGAR o sistema e o banco, pressione qualquer
echo     tecla nesta janela ou execute "parar.bat".
echo ===================================================
pause > nul
call "%BASE_DIR%\parar.bat"
