@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "TOOLS_DIR=%~dp0"
if "%TOOLS_DIR:~-1%"=="\" set "TOOLS_DIR=%TOOLS_DIR:~0,-1%"
for %%I in ("%TOOLS_DIR%\..") do set "BASE_DIR=%%~fI"
cd /d "%BASE_DIR%"

echo ==========================================================
echo   REDEFINIR SENHA DE RESTAURACAO DE BACKUP
echo               Site Gerencial
echo ==========================================================
echo.
echo Esta ferramenta gera uma nova senha aleatoria de restauracao
echo e grava apenas o hash criptografico no arquivo .env.
echo A senha anterior deixara de funcionar imediatamente.
echo.

set "PHP_BIN=%BASE_DIR%\runtime\php\php.exe"
if not exist "%PHP_BIN%" set "PHP_BIN=php"

for /f "usebackq delims=" %%U in (`whoami`) do set "WIN_USER=%%U"

"%PHP_BIN%" "%BASE_DIR%\artisan" backup:reset-password --actor="%WIN_USER%"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
