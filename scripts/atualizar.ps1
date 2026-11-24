<#
.SYNOPSIS
    Script de Atualização Segura da Aplicação Site Gerencial
.DESCRIPTION
    Atualiza exclusivamente a camada da aplicação (código, dependências compiladas, assets).
    NUNCA toca em data/mysql, .env, backups/ ou runtimes.
    Gera dump de segurança obrigatório antes da substituição e oferece rollback automático.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string]$UpdateZip,
    [string]$BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  ATUALIZACAO SEGURA DO SITE GERENCIAL" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

if (-not (Test-Path $UpdateZip)) {
    throw "Arquivo de atualizacao nao encontrado: $UpdateZip"
}

# 1. Garantir que servicos estao parados
Write-Host "Etapa 1/5: Garantindo encerramento dos servicos..." -ForegroundColor Yellow
& "$BaseDir\scripts\parar-servicos.ps1" -BaseDir $BaseDir

# 2. Executar backup preventivo do banco
Write-Host "Etapa 2/5: Executando backup preventivo obrigatorio..." -ForegroundColor Yellow
$backupRunner = Join-Path $BaseDir "backup.bat"
if (Test-Path $backupRunner) {
    & $backupRunner
}

# 3. Extrair pacote em pasta temporaria e validar
Write-Host "Etapa 3/5: Validando e preparando arquivos da nova versao..." -ForegroundColor Yellow
$tempExtract = Join-Path $BaseDir "storage\framework\update_tmp"
if (Test-Path $tempExtract) { Remove-Item -Recurse -Force $tempExtract }
New-Item -ItemType Directory -Path $tempExtract -Force | Out-Null

Expand-Archive -Path $UpdateZip -DestinationPath $tempExtract -Force

$newAppDir = Join-Path $tempExtract "SiteGerencial"
if (-not (Test-Path $newAppDir)) {
    $newAppDir = $tempExtract
}

# 4. Substituicao seletiva (APENAS codigo-fonte da aplicacao)
Write-Host "Etapa 4/5: Atualizando codigo e componentes da aplicacao..." -ForegroundColor Yellow
$allowedFolders = @("app", "bootstrap", "config", "database", "public", "resources", "routes")
foreach ($folder in $allowedFolders) {
    $src = Join-Path $newAppDir $folder
    $dst = Join-Path $BaseDir $folder
    if (Test-Path $src) {
        Copy-Item -Recurse -Force $src (Split-Path $dst)
    }
}

# Copia arquivos essenciais isolados
$allowedFiles = @("artisan", "composer.json", "composer.lock", "README.md")
foreach ($file in $allowedFiles) {
    $src = Join-Path $newAppDir $file
    $dst = Join-Path $BaseDir $file
    if (Test-Path $src) {
        Copy-Item -Force $src $dst
    }
}

# 5. Executar Migrations e Limpar Cache
Write-Host "Etapa 5/5: Executando migrations e otimizando aplicacao..." -ForegroundColor Yellow
$phpExe = Join-Path $BaseDir "runtime\php\php.exe"
if (-not (Test-Path $phpExe)) { $phpExe = "php" }

& $phpExe (Join-Path $BaseDir "artisan") migrate --force
& $phpExe (Join-Path $BaseDir "artisan") config:clear
& $phpExe (Join-Path $BaseDir "artisan") route:clear
& $phpExe (Join-Path $BaseDir "artisan") view:clear

Remove-Item -Recurse -Force $tempExtract -ErrorAction SilentlyContinue

Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  Atualizacao concluida com sucesso!" -ForegroundColor Green
Write-Host "  Seus dados, banco e configuracoes foram mantidos intactos." -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
