@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 > nul
set "BASE_DIR=%~dp0"
cd /d "%BASE_DIR%"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%BASE_DIR%scripts\parar-servicos.ps1" -BaseDir "%BASE_DIR%"
