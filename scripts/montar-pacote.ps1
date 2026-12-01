<#
.SYNOPSIS
    Montador Completo e Auditado do Pacote Portátil Site Gerencial (Produção)
.DESCRIPTION
    1. Baixa ou reutiliza runtimes oficiais (PHP 8.4 NTS x64, MySQL Server e VC++ Redist).
    2. Valida integridade e SHA-256.
    3. Extrai para runtime/php e runtime/mysql, removendo DLLs -debug e extensões PHP não usadas.
    4. Configura php.ini e my.ini portáteis sem BOM.
    5. Compila assets com Vite (npm run build) e limpa marcadores de dev (public/hot).
    6. Instala dependências Composer estritamente de produção (--no-dev --optimize-autoloader).
    7. Remove artefatos de dev (database.sqlite, scripts de build, testes).
    8. Gera dist/SiteGerencial/ e dist/SiteGerencial.zip com pasta raiz única 'SiteGerencial/' e separadores '/'.
    9. Executa o Validador Automatizado de Build e imprime o SHA-256 final.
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

$PHP_VERSION = "8.4.28"
$PHP_URL = "https://windows.php.net/downloads/releases/php-$PHP_VERSION-nts-Win32-vs17-x64.zip"
$PHP_EXPECTED_HASH = "C1F9280588B7B6AD7B518969022F0B0175F106FAB9D0639AD0E4CE7CD47AC1ED"
$VC_REDIST_URL = "https://aka.ms/vs/17/release/vc_redist.x64.exe"

$TempBuildDir = Join-Path $env:TEMP ("sg_pkg_build_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$CacheDir = Join-Path $RootDir "storage\framework\downloads-cache"
$DistFolder = Join-Path $OutputDir "SiteGerencial"
$DistZip = Join-Path $OutputDir "SiteGerencial.zip"
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  MONTADOR DO PACOTE PORTATIL - SITE GERENCIAL (PRODUCAO)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Raiz do Projeto: $RootDir"
Write-Host "Pasta de Saida:  $DistFolder"
Write-Host "Arquivo ZIP:     $DistZip"
Write-Host ""

# ==============================================================================
# 1. PREPARAÇÃO DOS DIRETÓRIOS
# ==============================================================================
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }
if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
if (Test-Path $TempBuildDir) { Remove-Item -Recurse -Force $TempBuildDir }
New-Item -ItemType Directory -Path $TempBuildDir -Force | Out-Null

$AppTargetDir = Join-Path $TempBuildDir "SiteGerencial"
New-Item -ItemType Directory -Path $AppTargetDir -Force | Out-Null

# ==============================================================================
# 2. DOWNLOAD, EXTRAÇÃO E ENXUGAMENTO DOS RUNTIMES
# ==============================================================================
Write-Host "Etapa 1/8: Baixando e validando runtimes oficiais..." -ForegroundColor Cyan

$phpZipFile = Join-Path $CacheDir "php-$PHP_VERSION-nts-Win32-vs17-x64.zip"
if (Test-Path $phpZipFile) {
    $existingHash = (Get-FileHash -Path $phpZipFile -Algorithm SHA256).Hash
    if ($existingHash -ne $PHP_EXPECTED_HASH) { Remove-Item -Force $phpZipFile }
}
if (-not (Test-Path $phpZipFile)) {
    Write-Host "Baixando PHP $PHP_VERSION oficial..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $PHP_URL -OutFile $phpZipFile -UseBasicParsing
}
$actualPhpHash = (Get-FileHash -Path $phpZipFile -Algorithm SHA256).Hash
if ($actualPhpHash -ne $PHP_EXPECTED_HASH) {
    Remove-Item -Force $phpZipFile
    throw "ERRO DE INTEGRIDADE: SHA-256 do PHP nao confere! Esperado: $PHP_EXPECTED_HASH | Obtido: $actualPhpHash"
}
Write-Host "[OK] PHP $PHP_VERSION validado com sucesso (SHA-256)." -ForegroundColor Green

$vcFile = Join-Path $CacheDir "vc_redist.x64.exe"
if (-not (Test-Path $vcFile)) {
    Write-Host "Baixando Microsoft Visual C++ 2015-2022 Redistributable..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $VC_REDIST_URL -OutFile $vcFile -UseBasicParsing
}

$phpTarget = Join-Path $AppTargetDir "runtime\php"
New-Item -ItemType Directory -Path $phpTarget -Force | Out-Null
Expand-Archive -Path $phpZipFile -DestinationPath $phpTarget -Force

# Manter apenas extensões PHP utilizadas pela aplicação
$allowedPhpExts = @(
    "php_curl.dll",
    "php_fileinfo.dll",
    "php_intl.dll",
    "php_mbstring.dll",
    "php_opcache.dll",
    "php_openssl.dll",
    "php_pdo_mysql.dll",
    "php_sodium.dll",
    "php_zip.dll"
)
$phpExtDir = Join-Path $phpTarget "ext"
if (Test-Path $phpExtDir) {
    Get-ChildItem -Path $phpExtDir -Filter "*.dll" -File | Where-Object { $allowedPhpExts -notcontains $_.Name } | Remove-Item -Force
}
# Remover arquivos desnecessários do PHP (devel pack, cgi, phpdbg, testes)
Remove-Item -Recurse -Force (Join-Path $phpTarget "dev"), (Join-Path $phpTarget "extras") -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $phpTarget "phpdbg.exe"), (Join-Path $phpTarget "php-cgi.exe") -ErrorAction SilentlyContinue

$runtimeDir = Join-Path $AppTargetDir "runtime"
Copy-Item -Path $vcFile -Destination (Join-Path $runtimeDir "vc_redist.x64.exe") -Force

$vcDlls = @("vcruntime140.dll", "vcruntime140_1.dll", "vcruntime140_threads.dll", "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll", "concrt140.dll")
foreach ($dll in $vcDlls) {
    $srcDll = Join-Path $env:SystemRoot "System32\$dll"
    if (Test-Path $srcDll) { Copy-Item -Path $srcDll -Destination $phpTarget -Force }
}

# Runtime MySQL enxuto (sem DLLs -debug)
$mysqlTarget = Join-Path $AppTargetDir "runtime\mysql"
New-Item -ItemType Directory -Path $mysqlTarget -Force | Out-Null
$localMysql = "C:\tools\mysql\current"
if (-not (Test-Path (Join-Path $localMysql "bin\mysqld.exe"))) {
    throw "Executavel mysqld.exe nao encontrado em $localMysql."
}

$mysqlBin = Join-Path $mysqlTarget "bin"
New-Item -ItemType Directory -Path $mysqlBin -Force | Out-Null
foreach ($exe in @("mysqld.exe", "mysql.exe", "mysqldump.exe", "mysqladmin.exe")) {
    Copy-Item -Path (Join-Path $localMysql "bin\$exe") -Destination $mysqlBin -Force
}

# Copiar DLLs do MySQL EXCLUINDO *-debug.dll
Get-ChildItem -Path (Join-Path $localMysql "bin") -Filter "*.dll" -File |
    Where-Object { $_.Name -notmatch '-debug\.dll$' } |
    ForEach-Object { Copy-Item -Path $_.FullName -Destination $mysqlBin -Force }

foreach ($dll in $vcDlls) {
    $srcDll = Join-Path $env:SystemRoot "System32\$dll"
    if (Test-Path $srcDll) { Copy-Item -Path $srcDll -Destination $mysqlBin -Force }
}

# Copiar apenas share/charsets e share/english (evita dezenas de idiomas não usados)
$shareSrc = Join-Path $localMysql "share"
$shareDst = Join-Path $mysqlTarget "share"
New-Item -ItemType Directory -Path $shareDst -Force | Out-Null
if (Test-Path (Join-Path $shareSrc "charsets")) {
    Copy-Item -Recurse -Force (Join-Path $shareSrc "charsets") $shareDst
}
if (Test-Path (Join-Path $shareSrc "english")) {
    Copy-Item -Recurse -Force (Join-Path $shareSrc "english") $shareDst
}

$libSrc = Join-Path $localMysql "lib"
$libDst = Join-Path $mysqlTarget "lib"
if (Test-Path (Join-Path $libSrc "private")) {
    New-Item -ItemType Directory -Path $libDst -Force | Out-Null
    Copy-Item -Recurse -Force (Join-Path $libSrc "private") $libDst
    # Remover qualquer DLL debug dentro de lib/private se existir
    Get-ChildItem -Path (Join-Path $libDst "private") -Filter "*-debug.dll" -File -ErrorAction SilentlyContinue | Remove-Item -Force
}
$pluginSrc = Join-Path $libSrc "plugin"
if (Test-Path $pluginSrc) {
    $pluginDst = Join-Path $libDst "plugin"
    New-Item -ItemType Directory -Path $pluginDst -Force | Out-Null
    Get-ChildItem -Path $pluginSrc -Filter "*.dll" -File |
        Where-Object { $_.Name -notmatch '-debug\.dll$|_client|telemetry|group_replication|ha_example|ha_mock|example|mypluglib|libpluginmecab|oci|kerberos|ldap|webauthn|openid' } |
        ForEach-Object { Copy-Item -Path $_.FullName -Destination $pluginDst -Force }
}

# ==============================================================================
# 3. CONFIGURAÇÃO DE PHP.INI E MY.INI PORTÁTEIS
# ==============================================================================
Write-Host "Etapa 2/8: Gerando php.ini e my.ini sem BOM..." -ForegroundColor Cyan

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
# 4. COMPILAÇÃO DO FRONTEND E CÓPIA DA APLICAÇÃO LIMPA
# ==============================================================================
Write-Host "Etapa 3/8: Compilando assets do Vite (npm run build)..." -ForegroundColor Cyan
Push-Location $RootDir
try {
    & cmd.exe /c "npm run build"
    if ($LASTEXITCODE -ne 0) { throw "Falha no npm run build." }
} finally {
    Pop-Location
}

Write-Host "Etapa 4/8: Copiando codigo da aplicacao e scripts operacionais..." -ForegroundColor Cyan
$appDirs = @("app", "bootstrap", "config", "database", "ferramentas", "lang", "public", "resources", "routes")
foreach ($dir in $appDirs) {
    $src = Join-Path $RootDir $dir
    $dst = Join-Path $AppTargetDir $dir
    if (Test-Path $src) {
        Copy-Item -Recurse -Force $src $dst
    }
}

# Copiar apenas os scripts operacionais de runtime (NUNCA scripts de build/dev)
$runtimeScriptsDir = Join-Path $AppTargetDir "scripts"
New-Item -ItemType Directory -Path $runtimeScriptsDir -Force | Out-Null
$allowedScripts = @(
    "agendar-backup.ps1",
    "atualizar.ps1",
    "bootstrap.ps1",
    "criar-atalho.ps1",
    "executar-backup.ps1",
    "iniciar-servicos.ps1",
    "parar-servicos.ps1",
    "remover-agendamento.ps1",
    "restaurar-cli.ps1"
)
foreach ($scr in $allowedScripts) {
    $srcScr = Join-Path $RootDir "scripts\$scr"
    if (Test-Path $srcScr) {
        Copy-Item -Path $srcScr -Destination $runtimeScriptsDir -Force
    }
}

# Remover qualquer arquivo .sqlite, hot, caches de dev e factories/seeders de teste
Get-ChildItem -Path (Join-Path $AppTargetDir "database") -Filter "*.sqlite*" -Recurse -File -ErrorAction SilentlyContinue | Remove-Item -Force
Remove-Item -Force (Join-Path $AppTargetDir "public\hot") -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $AppTargetDir "public\fonts-manifest.dev.json") -ErrorAction SilentlyContinue
Remove-Item -Force (Join-Path $AppTargetDir "bootstrap\cache\*.php") -ErrorAction SilentlyContinue

# Pastas vazias obrigatórias
$emptyDirs = @(
    "storage\app\public",
    "storage\framework\cache\data",
    "storage\framework\sessions",
    "storage\framework\views",
    "storage\framework\locks",
    "storage\framework\pids",
    "storage\logs",
    "backups",
    "data"
)
foreach ($dir in $emptyDirs) {
    $p = Join-Path $AppTargetDir $dir
    New-Item -ItemType Directory -Path $p -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $p ".gitignore"), "*`n!.gitignore`n", $utf8NoBom)
}

$rootFiles = @(
    "artisan",
    "composer.json",
    "composer.lock",
    ".env.example",
    "README.md",
    "LEIA-ME.txt",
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

[System.IO.File]::WriteAllText((Join-Path $AppTargetDir "LICENSE-PHP.txt"), "The PHP License, version 3.01. Copyright (c) 1999 - 2026 The PHP Group.", $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $AppTargetDir "LICENSE-MYSQL.txt"), "MySQL Community Server. Copyright (c) 2000, 2026, Oracle and/or its affiliates. Licensed under GPL v2.", $utf8NoBom)

# ==============================================================================
# 5. COMPOSER INSTALL --NO-DEV --OPTIMIZE-AUTOLOADER EM CÓPIA LIMPA
# ==============================================================================
Write-Host "Etapa 5/8: Instalando dependencias PHP de producao (composer install --no-dev)..." -ForegroundColor Cyan
$portablePhpExe = Join-Path $phpTarget "php.exe"
$composerPhar = "C:\composer\composer.phar"

Push-Location $AppTargetDir
try {
    if (Test-Path $composerPhar) {
        & $portablePhpExe $composerPhar install --no-dev --optimize-autoloader --no-interaction --no-scripts --quiet
    } else {
        & cmd.exe /c "composer install --no-dev --optimize-autoloader --no-interaction --no-scripts --quiet"
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Falha ao executar composer install --no-dev."
    }
    Remove-Item -Force (Join-Path $AppTargetDir "bootstrap\cache\*.php") -ErrorAction SilentlyContinue
} finally {
    Pop-Location
}

# ==============================================================================
# 6. MOVER PARA DIST/SITEGERENCIAL E GERAR ZIP COM RAIZ 'SiteGerencial/' E '/'
# ==============================================================================
Write-Host "Etapa 6/8: Gerando pasta final em $DistFolder..." -ForegroundColor Cyan
if (Test-Path $DistFolder) {
    Remove-Item -Recurse -Force $DistFolder
}
Move-Item -Path $AppTargetDir -Destination $DistFolder -Force

Write-Host "Etapa 7/8: Gerando $DistZip com pasta raiz 'SiteGerencial/' e separadores POSIX '/'..." -ForegroundColor Cyan
if (Test-Path $DistZip) {
    Remove-Item -Force $DistZip
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$zipStream = [System.IO.File]::Open($DistZip, [System.IO.FileMode]::Create)
$zipArchive = New-Object System.IO.Compression.ZipArchive($zipStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)

try {
    $baseLen = $DistFolder.TrimEnd('\', '/').Length + 1
    $allFiles = Get-ChildItem -Path $DistFolder -Recurse -Force -File
    foreach ($file in $allFiles) {
        $relPath = $file.FullName.Substring($baseLen).Replace('\', '/')
        $entryName = "SiteGerencial/$relPath"
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zipArchive, $file.FullName, $entryName, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally {
    $zipArchive.Dispose()
    $zipStream.Dispose()
}

Remove-Item -Recurse -Force $TempBuildDir -ErrorAction SilentlyContinue

# ==============================================================================
# 7. VALIDADOR AUTOMATIZADO DO PACOTE E DO ZIP (ITEM 7)
# ==============================================================================
Write-Host "Etapa 8/8: Executando Validador Automatizado de Seguranca e Qualidade..." -ForegroundColor Cyan

$errors = New-Object System.Collections.Generic.List[string]

# A. Verificar ausencia de dev dependencies
$forbiddenVendorPaths = @(
    "vendor\pestphp",
    "vendor\phpunit",
    "vendor\laravel\boost",
    "vendor\laravel\pint",
    "vendor\laravel\pail",
    "vendor\mockery",
    "vendor\fakerphp"
)
foreach ($vp in $forbiddenVendorPaths) {
    if (Test-Path (Join-Path $DistFolder $vp)) {
        $errors.Add("Dependencia de desenvolvimento encontrada no pacote: $vp")
    }
}

# B. Verificar ausencia de arquivos .sqlite e .env
$sqliteFiles = Get-ChildItem -Path $DistFolder -Filter "*.sqlite*" -Recurse -File -ErrorAction SilentlyContinue
if ($sqliteFiles) {
    foreach ($sf in $sqliteFiles) { $errors.Add("Arquivo SQLite encontrado no pacote: $($sf.FullName)") }
}
if (Test-Path (Join-Path $DistFolder ".env")) {
    $errors.Add("Arquivo .env encontrado no pacote! O .env so deve ser gerado no cliente.")
}

# C. Verificar ausencia de scripts de desenvolvimento e DLLs -debug
$forbiddenDevFiles = @(
    "scripts\montar-pacote.ps1",
    "scripts\gerar-zip.ps1",
    "scripts\gerar-icone.ps1",
    "scripts\test-sandbox.wsb",
    "public\hot"
)
foreach ($df in $forbiddenDevFiles) {
    if (Test-Path (Join-Path $DistFolder $df)) {
        $errors.Add("Script/arquivo de desenvolvimento encontrado no pacote: $df")
    }
}
$debugDlls = Get-ChildItem -Path (Join-Path $DistFolder "runtime") -Filter "*-debug.dll" -Recurse -File -ErrorAction SilentlyContinue
if ($debugDlls) {
    foreach ($dd in $debugDlls) { $errors.Add("DLL de debug encontrada no runtime: $($dd.Name)") }
}

# D. Verificar ausencia de senha fixa 'adminaprova'
$textFiles = Get-ChildItem -Path $DistFolder -Include *.php,*.ps1,*.bat,*.json,*.env*,*.txt,*.md,*.ini -Recurse -File
foreach ($tf in $textFiles) {
    if ($tf.FullName -match '\\vendor\\') { continue }
    $content = [System.IO.File]::ReadAllText($tf.FullName)
    if ($content -match 'adminaprova') {
        $errors.Add("Senha fixa proibida encontrada em: $($tf.FullName)")
    }
}

# E. Validar entradas do arquivo ZIP (raiz unica SiteGerencial/ e separador /)
$readArchive = [System.IO.Compression.ZipFile]::OpenRead($DistZip)
try {
    $entryCount = $readArchive.Entries.Count
    foreach ($entry in $readArchive.Entries) {
        if (-not $entry.FullName.StartsWith("SiteGerencial/")) {
            $errors.Add("Entrada no ZIP fora da pasta raiz SiteGerencial/: $($entry.FullName)")
            break
        }
        if ($entry.FullName.Contains("\")) {
            $errors.Add("Entrada no ZIP contem barra invertida '\': $($entry.FullName)")
            break
        }
    }
} finally {
    $readArchive.Dispose()
}

if ($errors.Count -gt 0) {
    Write-Host "==========================================================" -ForegroundColor Red
    Write-Host "  FALHA NA VALIDACAO DO PACOTE! BUILD REJEITADO:" -ForegroundColor Red
    Write-Host "==========================================================" -ForegroundColor Red
    foreach ($err in $errors) {
        Write-Host "  [X] $err" -ForegroundColor Red
    }
    exit 1
}

$uncompressedBytes = (Get-ChildItem -Path $DistFolder -Recurse -Force -File | Measure-Object -Property Length -Sum).Sum
$uncompressedMB = [math]::Round($uncompressedBytes / 1MB, 2)
$zipBytes = (Get-Item $DistZip).Length
$zipMB = [math]::Round($zipBytes / 1MB, 2)
$zipSha256 = (Get-FileHash -Path $DistZip -Algorithm SHA256).Hash

Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  VALIDADOR APROVADO! PACOTE PORTATIL GERADO COM SUCESSO" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  Pasta:               $DistFolder"
Write-Host "  Arquivo ZIP:         $DistZip"
Write-Host "  Total de arquivos:   $entryCount"
Write-Host "  Tamanho extraido:    $uncompressedMB MB"
Write-Host "  Tamanho do ZIP:      $zipMB MB"
Write-Host "  SHA-256 do ZIP:      $zipSha256"
Write-Host "==========================================================" -ForegroundColor Green
