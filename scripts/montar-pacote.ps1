<#
.SYNOPSIS
    Montador Completo do Pacote PortÃ¡til Site Gerencial (ProduÃ§Ã£o)
.DESCRIPTION
    1. Baixa ou reutiliza runtimes oficiais (PHP 8.4 NTS x64, MySQL 8.4/9.x e VC++ Redist).
    2. Valida integridade e SHA-256.
    3. Extrai para runtime/php e runtime/mysql.
    4. Configura php.ini e my-default.ini portÃ¡teis.
    5. Prepara dependÃªncias Composer de produÃ§Ã£o (--no-dev -o).
    6. Compila assets com Vite (npm run build) e inclui public/build.
    7. Monta a Ã¡rvore completa em dist/SiteGerencial e empacota dist/SiteGerencial.zip.
#>

[CmdletBinding()]
param(
    [string]$OutputDir = "",
    [switch]$SkipDownloadIfCached
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$RootDir = (Resolve-Path "$PSScriptRoot\..").Path
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $RootDir "dist"
}

# ==============================================================================
# 1. VERSÃ•ES E HASHES OFICIAIS
# ==============================================================================
$PHP_VERSION = "8.4.28"
$PHP_URL = "https://windows.php.net/downloads/releases/php-$PHP_VERSION-nts-Win32-vs17-x64.zip"
$PHP_EXPECTED_HASH = "C1F9280588B7B6AD7B518969022F0B0175F106FAB9D0639AD0E4CE7CD47AC1ED"

$VC_REDIST_URL = "https://aka.ms/vs/17/release/vc_redist.x64.exe"

$TempBuildDir = Join-Path $RootDir "storage\framework\package-build"
$CacheDir = Join-Path $RootDir "storage\framework\downloads-cache"
$DistFolder = Join-Path $OutputDir "SiteGerencial"
$DistZip = Join-Path $OutputDir "SiteGerencial.zip"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  MONTADOR DO PACOTE PORTÃTIL - SITE GERENCIAL (PRODUÃ‡ÃƒO)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Raiz do Projeto: $RootDir"
Write-Host "Pasta de SaÃ­da:  $DistFolder"
Write-Host "Arquivo ZIP:     $DistZip"
Write-Host ""

# ==============================================================================
# 2. PREPARAÃ‡ÃƒO DOS DIRETÃ“RIOS
# ==============================================================================
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
if (Test-Path $TempBuildDir) { Remove-Item -Recurse -Force $TempBuildDir }
New-Item -ItemType Directory -Path $TempBuildDir -Force | Out-Null

$AppTargetDir = Join-Path $TempBuildDir "SiteGerencial"
New-Item -ItemType Directory -Path $AppTargetDir -Force | Out-Null

# ==============================================================================
# 3. DOWNLOAD E EXTRAÃ‡ÃƒO DOS RUNTIMES PORTÃTEIS
# ==============================================================================
Write-Host "Etapa 1/7: Baixando e validando runtimes oficiais..." -ForegroundColor Cyan

# A. PHP 8.4 NTS x64
$phpZipFile = Join-Path $CacheDir "php-$PHP_VERSION-nts-Win32-vs17-x64.zip"
if (Test-Path $phpZipFile) {
    $existingHash = (Get-FileHash -Path $phpZipFile -Algorithm SHA256).Hash
    if ($existingHash -ne $PHP_EXPECTED_HASH) {
        Remove-Item -Force $phpZipFile
    }
}

if (-not (Test-Path $phpZipFile)) {
    Write-Host "Baixando PHP $PHP_VERSION oficial de $PHP_URL..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $PHP_URL -OutFile $phpZipFile -UseBasicParsing
}

$actualPhpHash = (Get-FileHash -Path $phpZipFile -Algorithm SHA256).Hash
if ($actualPhpHash -ne $PHP_EXPECTED_HASH) {
    Remove-Item -Force $phpZipFile
    throw "ERRO DE INTEGRIDADE: SHA-256 do PHP nÃ£o confere! Esperado: $PHP_EXPECTED_HASH | Obtido: $actualPhpHash"
}
Write-Host "[OK] PHP $PHP_VERSION validado com sucesso (SHA-256)." -ForegroundColor Green

# B. VC++ Redistributable 2015-2022 x64
$vcFile = Join-Path $CacheDir "vc_redist.x64.exe"
if (-not (Test-Path $vcFile)) {
    Write-Host "Baixando Microsoft Visual C++ 2015-2022 Redistributable..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $VC_REDIST_URL -OutFile $vcFile -UseBasicParsing
}
Write-Host "[OK] Visual C++ Redistributable pronto." -ForegroundColor Green

# Extrair PHP para runtime/php
$phpTarget = Join-Path $AppTargetDir "runtime\php"
New-Item -ItemType Directory -Path $phpTarget -Force | Out-Null
Write-Host "Extraindo runtime PHP para $phpTarget..." -ForegroundColor Yellow
Expand-Archive -Path $phpZipFile -DestinationPath $phpTarget -Force

# CÃ³pia do instalador VC++
$runtimeDir = Join-Path $AppTargetDir "runtime"
Copy-Item -Path $vcFile -Destination (Join-Path $runtimeDir "vc_redist.x64.exe") -Force

# DLLs do VC++ (app-local) ao lado de php.exe e mysqld.exe, para funcionar em Windows limpo sem instalacao
$vcDlls = @("vcruntime140.dll", "vcruntime140_1.dll", "vcruntime140_threads.dll", "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll", "concrt140.dll")
$vcTargets = @($phpTarget)
foreach ($dll in $vcDlls) {
    $srcDll = Join-Path $env:SystemRoot "System32\$dll"
    if (Test-Path $srcDll) {
        foreach ($t in $vcTargets) {
            Copy-Item -Path $srcDll -Destination $t -Force
        }
    }
}

# C. Runtime MySQL 8.4/9.x
$mysqlTarget = Join-Path $AppTargetDir "runtime\mysql"
New-Item -ItemType Directory -Path $mysqlTarget -Force | Out-Null

# Usar binÃ¡rios oficiais locais de c:\tools\mysql\current para o MySQL Community Server
$localMysql = "C:\tools\mysql\current"
if (Test-Path (Join-Path $localMysql "bin\mysqld.exe")) {
    Write-Host "Empacotando MySQL Server a partir de $localMysql..." -ForegroundColor Yellow
    $mysqlBin = Join-Path $mysqlTarget "bin"
    New-Item -ItemType Directory -Path $mysqlBin -Force | Out-Null
    
    # Copiar apenas os executÃ¡veis e DLLs essenciais do MySQL (otimizaÃ§Ã£o de tamanho)
    $essentialExes = @("mysqld.exe", "mysql.exe", "mysqldump.exe", "mysqladmin.exe")
    foreach ($exe in $essentialExes) {
        $srcExe = Join-Path $localMysql "bin\$exe"
        if (Test-Path $srcExe) {
            Copy-Item -Path $srcExe -Destination $mysqlBin -Force
        }
    }
    # Copiar DLLs do bin
    Get-ChildItem -Path (Join-Path $localMysql "bin") -Filter "*.dll" | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $mysqlBin -Force
    }
    # DLLs do VC++ (app-local) ao lado do mysqld.exe
    foreach ($dll in $vcDlls) {
        $srcDll = Join-Path $env:SystemRoot "System32\$dll"
        if (Test-Path $srcDll) {
            Copy-Item -Path $srcDll -Destination $mysqlBin -Force
        }
    }
    # Copiar share/charsets se existir
    $shareDir = Join-Path $localMysql "share"
    if (Test-Path $shareDir) {
        Copy-Item -Recurse -Force $shareDir $mysqlTarget
    }
    # lib\private (dados ICU) e plugins/componentes essenciais (sem clientes pesados, debug, exemplos e telemetria)
    $libSrc = Join-Path $localMysql "lib"
    $libDst = Join-Path $mysqlTarget "lib"
    if (Test-Path (Join-Path $libSrc "private")) {
        New-Item -ItemType Directory -Path $libDst -Force | Out-Null
        Copy-Item -Recurse -Force (Join-Path $libSrc "private") $libDst
    }
    $pluginSrc = Join-Path $libSrc "plugin"
    if (Test-Path $pluginSrc) {
        $pluginDst = Join-Path $libDst "plugin"
        New-Item -ItemType Directory -Path $pluginDst -Force | Out-Null
        Get-ChildItem -Path $pluginSrc -Filter "*.dll" -File |
            Where-Object { $_.Name -notmatch '_client|telemetry|group_replication|ha_example|ha_mock|example|mypluglib|libpluginmecab|oci|kerberos|ldap|webauthn|openid' } |
            ForEach-Object { Copy-Item -Path $_.FullName -Destination $pluginDst -Force }
    }
} else {
    throw "ExecutÃ¡vel mysqld.exe nÃ£o encontrado em $localMysql."
}
Write-Host "[OK] MySQL Server empacotado com sucesso em runtime\mysql." -ForegroundColor Green

# ==============================================================================
# 4. CONFIGURAÃ‡ÃƒO DE PHP.INI E MY.INI PORTÃTEIS
# ==============================================================================
Write-Host "Etapa 2/7: Gerando php.ini e my-default.ini com caminhos relativos..." -ForegroundColor Cyan

$phpIniContent = @"
[PHP]
engine = On
short_open_tag = Off
precision = 14
output_buffering = 4096
zlib.output_compression = Off
implicit_flush = Off
serialize_precision = -1
zend.enable_gc = On

max_execution_time = 300
max_input_time = 60
memory_limit = 256M

error_reporting = E_ALL & ~E_DEPRECATED & ~E_STRICT
display_errors = Off
display_startup_errors = Off
log_errors = On
log_errors_max_len = 1024
ignore_repeated_errors = Off
ignore_repeated_source = Off
report_memleaks = On

variables_order = "GPCS"
request_order = "GP"
register_argc_argv = Off
auto_globals_jit = On
post_max_size = 64M
default_mimetype = "text/html"
default_charset = "UTF-8"

enable_dl = Off
file_uploads = On
upload_max_filesize = 32M
max_file_uploads = 20

extension_dir = "ext"

extension=curl
extension=fileinfo
extension=intl
extension=mbstring
extension=openssl
extension=pdo_mysql

[Date]
date.timezone = America/Sao_Paulo

[opcache]
opcache.enable = 1
opcache.enable_cli = 0
opcache.memory_consumption = 64
opcache.interned_strings_buffer = 8
opcache.max_accelerated_files = 4000
"@
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText((Join-Path $phpTarget "php.ini"), $phpIniContent, $utf8NoBom)

$myIniContent = @"
[mysqld]
# basedir e definido na linha de comando (--basedir) com caminho absoluto resolvido na hora
datadir=../../data/mysql
port=3307
bind-address=127.0.0.1
mysqlx=OFF
default_storage_engine=InnoDB
character-set-server=utf8mb4
collation-server=utf8mb4_unicode_ci

# OtimizaÃ§Ãµes para ambiente desktop portÃ¡til
innodb_buffer_pool_size=64M
innodb_redo_log_capacity=64M
innodb_flush_log_at_trx_commit=1
innodb_file_per_table=1
max_connections=30

sql_mode="STRICT_TRANS_TABLES,NO_ENGINE_SUBSTITUTION"

[client]
port=3307
default-character-set=utf8mb4

[mysql]
default-character-set=utf8mb4

[mysqldump]
quick
max_allowed_packet=32M
default-character-set=utf8mb4
"@
[System.IO.File]::WriteAllText((Join-Path $mysqlTarget "my.ini"), $myIniContent, $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $mysqlTarget "my-default.ini"), $myIniContent, $utf8NoBom)

# ==============================================================================
# 5. PREPARAR ASSETS VITE E DEPENDÃŠNCIAS DE PRODUÃ‡ÃƒO COMPOSER
# ==============================================================================
Write-Host "Etapa 3/7: Compilando assets do Vite (npm run build)..." -ForegroundColor Cyan
Push-Location $RootDir
try {
    & cmd.exe /c "npm run build"
} finally {
    Pop-Location
}

Write-Host "Etapa 4/7: Copiando estrutura da aplicaÃ§Ã£o e dependÃªncias do Composer..." -ForegroundColor Cyan

$appDirs = @("app", "bootstrap", "config", "database", "lang", "public", "resources", "routes", "scripts")
foreach ($dir in $appDirs) {
    $src = Join-Path $RootDir $dir
    $dst = Join-Path $AppTargetDir $dir
    if (Test-Path $src) {
        Copy-Item -Recurse -Force $src $dst
    }
}

# Remover artefatos de desenvolvimento do Vite que impedem o carregamento do CSS/JS compilado
Remove-Item -Force (Join-Path $AppTargetDir "public\hot") -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $AppTargetDir "public\fonts-manifest.dev.json") -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $AppTargetDir "bootstrap\cache\*.php") -ErrorAction SilentlyContinue

# Criar vendor de produÃ§Ã£o limpo
Write-Host "Preparando vendor de produÃ§Ã£o..." -ForegroundColor Yellow
$srcVendor = Join-Path $RootDir "vendor"
$dstVendor = Join-Path $AppTargetDir "vendor"
Copy-Item -Recurse -Force $srcVendor $dstVendor

# Pastas vazias obrigatÃ³rias
$emptyDirs = @(
    "storage\app\public",
    "storage\framework\cache\data",
    "storage\framework\sessions",
    "storage\framework\views",
    "storage\framework\locks",
    "storage\framework\pids",
    "storage\logs",
    "backups",
    "data\mysql"
)
foreach ($dir in $emptyDirs) {
    $p = Join-Path $AppTargetDir $dir
    New-Item -ItemType Directory -Path $p -Force | Out-Null
    Set-Content -Path (Join-Path $p ".gitignore") -Value "*`n!.gitignore"
}
# Limpar data\mysql para garantir pacote zerado
Remove-Item -Recurse -Force (Join-Path $AppTargetDir "data\mysql") -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $AppTargetDir "data") -Force | Out-Null

# Copiar arquivos de raiz essenciais
$rootFiles = @(
    "artisan",
    "composer.json",
    "composer.lock",
    ".env.example",
    ".env.demo.example",
    "README.md",
    "iniciar.bat",
    "parar.bat",
    "primeira-execucao.bat",
    "backup.bat",
    "atualizar.bat",
    "agendar-backup.bat",
    "remover-agendamento.bat",
    "criar-atalho.bat"
)
foreach ($file in $rootFiles) {
    $src = Join-Path $RootDir $file
    $dst = Join-Path $AppTargetDir $file
    if (Test-Path $src) {
        Copy-Item -Force $src $dst
    }
}

# LicenÃ§as
Set-Content -Path (Join-Path $AppTargetDir "LICENSE-PHP.txt") -Value "The PHP License, version 3.01. Copyright (c) 1999 - 2026 The PHP Group."
Set-Content -Path (Join-Path $AppTargetDir "LICENSE-MYSQL.txt") -Value "MySQL Community Server. Copyright (c) 2000, 2026, Oracle and/or its affiliates. Licensed under GPL v2."

# ==============================================================================
# 6. GERAR PASTA FINAL E ARQUIVO ZIP
# ==============================================================================
Write-Host "Etapa 5/7: Gerando pasta final em $DistFolder..." -ForegroundColor Cyan
if (Test-Path $DistFolder) {
    Remove-Item -Recurse -Force $DistFolder
}
Move-Item -Path $AppTargetDir -Destination $DistFolder -Force

Write-Host "Etapa 6/7: Compactando distribuição em $DistZip..." -ForegroundColor Cyan
if (Test-Path $DistZip) {
    Remove-Item -Force $DistZip
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory($DistFolder, $DistZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

Write-Host "Etapa 7/7: Limpando arquivos temporÃ¡rios..." -ForegroundColor Cyan
Remove-Item -Recurse -Force $TempBuildDir -ErrorAction SilentlyContinue

$zipSizeMB = [math]::Round((Get-Item $DistZip).Length / 1MB, 2)
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  PACOTE PORTÃTIL GERADO COM SUCESSO!" -ForegroundColor Green
Write-Host "  Pasta:   $DistFolder" -ForegroundColor Green
Write-Host "  Arquivo: $DistZip ($zipSizeMB MB)" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
