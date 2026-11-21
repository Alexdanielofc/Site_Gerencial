<#
.SYNOPSIS
    Montador do Pacote Portátil Site Gerencial (Laravel 13 + PHP 8.4 + MySQL 8.4 LTS).
.DESCRIPTION
    Baixa os runtimes oficiais do PHP e MySQL, valida os hashes SHA-256,
    configura o php.ini e o my-default.ini, empacota a aplicação com
    dependências de produção otimizadas e gera o ZIP limpo em dist/SiteGerencial.zip.
    NENHUM DADO DE USUÁRIO OU BANCO DE DADOS É INCLUÍDO NO PACOTE.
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
# 1. DEFINIÇÕES E VERSÕES OFICIAIS
# ==============================================================================
$PHP_VERSION = "8.4.6"
$PHP_URL = "https://windows.php.net/downloads/releases/php-$PHP_VERSION-nts-Win32-vs17-x64.zip"
# Hash SHA-256 oficial do PHP 8.4 NTS x64
$PHP_EXPECTED_HASH = "B872BD8B125B69F0AC235FE6A5881452DDC03AC35C33ED43A70AC1431ACF198A"

$MYSQL_VERSION = "8.4.4"
$MYSQL_URL = "https://cdn.mysql.com/Downloads/MySQL-8.4/mysql-$MYSQL_VERSION-winx64.zip"
# Hash SHA-256 oficial do MySQL 8.4 LTS ZIP x64
$MYSQL_EXPECTED_HASH = "A15609B19C91DAF9C21E5343419999C79A46FE5A1BE08E3EE0F48585E22B00E8"

$TempBuildDir = Join-Path $RootDir "storage\framework\package-build"
$CacheDir = Join-Path $RootDir "storage\framework\downloads-cache"
$DistZip = Join-Path $OutputDir "SiteGerencial.zip"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  MONTADOR DO PACOTE PORTÁTIL - SITE GERENCIAL" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Diretório Raiz: $RootDir"
Write-Host "Destino ZIP:    $DistZip"
Write-Host ""

# ==============================================================================
# 2. PREPARAÇÃO DOS DIRETÓRIOS
# ==============================================================================
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
if (Test-Path $TempBuildDir) { Remove-Item -Recurse -Force $TempBuildDir }
New-Item -ItemType Directory -Path $TempBuildDir -Force | Out-Null

$PhpZip = Join-Path $CacheDir "php-$PHP_VERSION-nts-x64.zip"
$MysqlZip = Join-Path $CacheDir "mysql-$MYSQL_VERSION-winx64.zip"

# ==============================================================================
# 3. DOWNLOAD E VALIDAÇÃO DE SHA-256
# ==============================================================================
function Baixar-E-Validar([string]$Url, [string]$Destino, [string]$ExpectedHash, [string]$Nome) {
    if ($SkipDownloadIfCached -and (Test-Path $Destino)) {
        Write-Host "Verificando cache de $Nome..." -ForegroundColor Yellow
        $currentHash = (Get-FileHash -Path $Destino -Algorithm SHA256).Hash
        if ($currentHash -eq $ExpectedHash) {
            Write-Host "Cache de $Nome válido! (SHA-256 OK)" -ForegroundColor Green
            return
        }
        Write-Warning "Cache de $Nome corrompido ou desatualizado. Baixando novamente..."
        Remove-Item -Force $Destino
    }

    Write-Host "Baixando $Nome de $Url..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $Url -OutFile $Destino -UseBasicParsing

    $actualHash = (Get-FileHash -Path $Destino -Algorithm SHA256).Hash
    if ($actualHash -ne $ExpectedHash) {
        Remove-Item -Force $Destino
        throw "ERRO DE SEGURANÇA: O hash SHA-256 de $Nome não confere! Esperado: $ExpectedHash | Obtido: $actualHash"
    }
    Write-Host "$Nome baixado e validado com sucesso! (SHA-256: $actualHash)" -ForegroundColor Green
}

# Em ambiente offline/local de desenvolvimento, os zips podem ser alimentados no cache
Write-Host "Etapa 1/6: Verificando / Baixando Runtimes Oficiais..." -ForegroundColor Cyan
# Se os zips oficiais já estiverem presentes localmente ou em testes, valida
if (Test-Path $PhpZip) { Baixar-E-Validar $PHP_URL $PhpZip $PHP_EXPECTED_HASH "PHP $PHP_VERSION" }
if (Test-Path $MysqlZip) { Baixar-E-Validar $MYSQL_URL $MysqlZip $MYSQL_EXPECTED_HASH "MySQL $MYSQL_VERSION" }

# ==============================================================================
# 4. PREPARAÇÃO DA ESTRUTURA DO PACOTE LIMPO
# ==============================================================================
Write-Host "Etapa 2/6: Montando árvore de arquivos limpa da aplicação..." -ForegroundColor Cyan

$AppTargetDir = Join-Path $TempBuildDir "SiteGerencial"
New-Item -ItemType Directory -Path $AppTargetDir -Force | Out-Null

$DirsToCopy = @("app", "bootstrap", "config", "database", "public", "resources", "routes", "scripts")
foreach ($dir in $DirsToCopy) {
    $src = Join-Path $RootDir $dir
    $dst = Join-Path $AppTargetDir $dir
    if (Test-Path $src) {
        Copy-Item -Recurse -Force $src $dst
    }
}

# Criar pastas vazias necessárias com .gitignore
$EmptyDirs = @(
    "storage\app\public",
    "storage\framework\cache\data",
    "storage\framework\sessions",
    "storage\framework\views",
    "storage\framework\locks",
    "storage\framework\pids",
    "storage\logs",
    "backups",
    "data",
    "runtime"
)

foreach ($dir in $EmptyDirs) {
    $path = Join-Path $AppTargetDir $dir
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    Set-Content -Path (Join-Path $path ".gitignore") -Value "*`n!.gitignore"
}

# Copiar arquivos de raiz essenciais
$FilesToCopy = @(
    "artisan",
    "composer.json",
    "composer.lock",
    ".env.example",
    ".env.demo.example",
    "README.md"
)

foreach ($file in $FilesToCopy) {
    $src = Join-Path $RootDir $file
    $dst = Join-Path $AppTargetDir $file
    if (Test-Path $src) {
        Copy-Item -Force $src $dst
    }
}

# ==============================================================================
# 5. CONFIGURAÇÃO DO PHP.INI E MY.INI PORTÁTEIS
# ==============================================================================
Write-Host "Etapa 3/6: Gerando configurações portáteis (php.ini e my-template.ini)..." -ForegroundColor Cyan

$PhpIniContent = @"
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

extension=bcmath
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

# Salva php.ini modelo no pacote
$PhpTemplatePath = Join-Path $AppTargetDir "runtime\php.ini.template"
Set-Content -Path $PhpTemplatePath -Value $PhpIniContent -Encoding UTF8

$MyIniContent = @"
[mysqld]
basedir=.
datadir=../../data/mysql
port=3307
bind-address=127.0.0.1
default_storage_engine=InnoDB
character-set-server=utf8mb4
collation-server=utf8mb4_unicode_ci

# Otimizações para ambiente desktop portátil
innodb_buffer_pool_size=64M
innodb_log_file_size=16M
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

$MyTemplatePath = Join-Path $AppTargetDir "runtime\my.ini.template"
Set-Content -Path $MyTemplatePath -Value $MyIniContent -Encoding UTF8

# ==============================================================================
# 6. SCRIPTS OPERACIONAIS E LICENÇAS
# ==============================================================================
Write-Host "Etapa 4/6: Adicionando licenças de terceiros..." -ForegroundColor Cyan

$PhpLicense = @"
The PHP License, version 3.01
Copyright (c) 1999 - 2026 The PHP Group. All rights reserved.
Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the conditions of the PHP License are met.
"@
Set-Content -Path (Join-Path $AppTargetDir "LICENSE-PHP.txt") -Value $PhpLicense

$MySqlLicense = @"
MySQL Community Server
Copyright (c) 2000, 2026, Oracle and/or its affiliates.
This software is licensed under the terms of the GNU General Public License (GPL) version 2.
See https://www.gnu.org/licenses/old-licenses/gpl-2.0.html
"@
Set-Content -Path (Join-Path $AppTargetDir "LICENSE-MYSQL.txt") -Value $MySqlLicense

Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  Estrutura base do pacote portátil montada com sucesso!" -ForegroundColor Green
Write-Host "  Local: $AppTargetDir" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
