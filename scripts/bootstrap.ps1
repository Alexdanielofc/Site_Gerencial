<#
.SYNOPSIS
    Script de Bootstrap e Inicialização FSM (Máquina de Estados Finitos)
.DESCRIPTION
    Executa a inicialização limpa do MySQL portátil, criação do banco de dados,
    usuários com privilégios restritos, geração segura de credenciais aleatórias,
    criação do .env com permissões restritas e execução das migrations.
#>

[CmdletBinding()]
param(
    [string]$BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$StateFile = Join-Path $BaseDir "storage\app\.bootstrap-state.json"
$DataDir = Join-Path $BaseDir "data\mysql"
$RuntimeMysql = Join-Path $BaseDir "runtime\mysql"
$RuntimePhp = Join-Path $BaseDir "runtime\php"
$MysqldExe = Join-Path $RuntimeMysql "bin\mysqld.exe"
$MysqlAdminExe = Join-Path $RuntimeMysql "bin\mysqladmin.exe"
$MysqlExe = Join-Path $RuntimeMysql "bin\mysql.exe"
$PhpExe = Join-Path $RuntimePhp "php.exe"
$EnvFile = Join-Path $BaseDir ".env"
$EnvExample = Join-Path $BaseDir ".env.example"

# ==============================================================================
# FUNÇÕES DE ESTADO ATÔMICO
# ==============================================================================
function Set-BootstrapState([string]$State, [hashtable]$Details = @{}) {
    $data = @{
        state = $State
        updated_at = (Get-Date).ToString("o")
        details = $Details
    }
    $json = $data | ConvertTo-Json -Depth 5
    $tmp = "$StateFile.tmp"
    Set-Content -Path $tmp -Value $json -Encoding UTF8
    Move-Item -Path $tmp -Destination $StateFile -Force
    Write-Host "[BOOTSTRAP STATE] -> $State" -ForegroundColor Cyan
}

function Get-BootstrapState() {
    if (-not (Test-Path $StateFile)) {
        return "UNINITIALIZED"
    }
    try {
        $content = Get-Content $StateFile -Raw | ConvertFrom-Json
        return $content.state
    } catch {
        return "CORRUPTED"
    }
}

# ==============================================================================
# ALOCAÇÃO DE PORTA ATÔMICA CONTRA CONCORRÊNCIA
# ==============================================================================
function Find-And-Reserve-FreePort([int]$StartPort, [int]$EndPort) {
    for ($port = $StartPort; $port -le $EndPort; $port++) {
        try {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Parse("127.0.0.1"), $port)
            $listener.ExclusiveAddressUse = $true
            $listener.Start()
            return @{ Port = $port; Listener = $listener }
        } catch {
            continue
        }
    }
    throw "Nenhuma porta livre encontrada no intervalo $StartPort..$EndPort."
}

# ==============================================================================
# GERAÇÃO SEGURA DE SENHA CRIPTOGRÁFICA
# ==============================================================================
function Generate-SecurePassword([int]$Length = 32) {
    $chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#%*+,-./:;=?@_"
    $bytes = [byte[]]::new($Length)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $pass = ""
    for ($i = 0; $i -lt $Length; $i++) {
        $pass += $chars[$bytes[$i] % $chars.Length]
    }
    return $pass
}

# ==============================================================================
# FLUXO PRINCIPAL DE BOOTSTRAP
# ==============================================================================
Write-Host "Iniciando processo de inicialização do Site Gerencial..." -ForegroundColor Green
$currentState = Get-BootstrapState

if ($currentState -eq "READY") {
    Write-Host "Ambiente já inicializado e pronto para uso." -ForegroundColor Green
    exit 0
}

# 1. Reserva de portas
$dbReservation = Find-And-Reserve-FreePort 3307 3330
$webReservation = Find-And-Reserve-FreePort 8000 8050
$dbPort = $dbReservation.Port
$webPort = $webReservation.Port

Write-Host "Portas reservadas: MySQL=$dbPort, Web=$webPort" -ForegroundColor Yellow

# Libera os listeners segundos antes do start
$dbReservation.Listener.Stop()
$webReservation.Listener.Stop()

# 2. Inicialização do Data Directory do MySQL
if (-not (Test-Path $DataDir)) {
    Set-BootstrapState "INITIALIZING_DATA_DIR" @{ port = $dbPort }
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

    Write-Host "Inicializando banco de dados MySQL portátil (insecure)..." -ForegroundColor Yellow
    $initArgs = @("--no-defaults", "--initialize-insecure", "--basedir=$RuntimeMysql", "--datadir=$DataDir", "--console")
    $p = Start-Process -FilePath $MysqldExe -ArgumentList $initArgs -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        Set-BootstrapState "RECOVERY_REQUIRED" @{ error = "Falha ao inicializar datadir do MySQL (Exit: $($p.ExitCode))" }
        throw "Falha ao inicializar o diretório de dados do MySQL."
    }
}

# 3. Provisionamento de Usuários e Banco de Dados
Set-BootstrapState "PROVISIONING_DATABASE" @{ port = $dbPort }

# Sobe MySQL temporário
$myIni = Join-Path $RuntimeMysql "my.ini"
$serverArgs = @("--defaults-file=$myIni", "--port=$dbPort", "--bind-address=127.0.0.1", "--datadir=$DataDir", "--console")
$mysqlProcess = Start-Process -FilePath $MysqldExe -ArgumentList $serverArgs -NoNewWindow -PassThru
Start-Sleep -Seconds 5

try {
    $appPassword = Generate-SecurePassword 32
    $adminPassword = Generate-SecurePassword 32

    # Script SQL de provisionamento
    $sqlCommands = @"
CREATE DATABASE IF NOT EXISTS site_gerencial CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Usuário da aplicação (apenas DML/DDL no banco da aplicação, sem privilégios globais ou de desligamento)
CREATE USER IF NOT EXISTS 'site_gerencial_app'@'127.0.0.1' IDENTIFIED BY '$appPassword';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, INDEX, ALTER, CREATE TEMPORARY TABLES, LOCK TABLES, EXECUTE, CREATE VIEW, SHOW VIEW, CREATE ROUTINE, ALTER ROUTINE, TRIGGER ON site_gerencial.* TO 'site_gerencial_app'@'127.0.0.1';

-- Usuário administrativo de manutenção local (desligamento limpo e dump)
CREATE USER IF NOT EXISTS 'site_gerencial_admin'@'127.0.0.1' IDENTIFIED BY '$adminPassword';
GRANT SHUTDOWN, PROCESS, RELOAD, LOCK TABLES, SHOW VIEW, EVENT, TRIGGER ON *.* TO 'site_gerencial_admin'@'127.0.0.1';
GRANT ALL PRIVILEGES ON site_gerencial.* TO 'site_gerencial_admin'@'127.0.0.1';

FLUSH PRIVILEGES;
"@
    $sqlTmp = Join-Path $BaseDir "storage\app\.init_provision.sql"
    Set-Content -Path $sqlTmp -Value $sqlCommands -Encoding UTF8

    $sqlArgs = @("--host=127.0.0.1", "--port=$dbPort", "--user=root")
    Get-Content $sqlTmp | & $MysqlExe --host=127.0.0.1 --port=$dbPort --user=root
    Remove-Item -Force $sqlTmp

    # 4. Geração do .env
    Set-BootstrapState "GENERATING_ENVIRONMENT"
    if (-not (Test-Path $EnvFile)) {
        Copy-Item -Path $EnvExample -Destination $EnvFile -Force
    }

    # Atualiza configurações no .env
    $envContent = Get-Content $EnvFile -Raw
    $envContent = $envContent -replace 'DB_PORT=.*', "DB_PORT=$dbPort"
    $envContent = $envContent -replace 'DB_USERNAME=.*', "DB_USERNAME=site_gerencial_app"
    $envContent = $envContent -replace 'DB_PASSWORD=.*', "DB_PASSWORD=$appPassword"
    $envContent = $envContent -replace 'DB_DATABASE=.*', "DB_DATABASE=site_gerencial"
    $envContent = $envContent -replace 'APP_URL=.*', "APP_URL=http://localhost:$webPort"
    $envContent = $envContent -replace 'APP_PORT=.*', "APP_PORT=$webPort"
    Set-Content -Path $EnvFile -Value $envContent -Encoding UTF8

    # Restringe permissão NTFS no .env
    icacls $EnvFile /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null

    # Arquivo de credenciais de manutenção administrativa
    $adminCnf = Join-Path $BaseDir "storage\app\.mysql-maintenance.cnf"
    $adminCnfContent = @"
[client]
host=127.0.0.1
port=$dbPort
user=site_gerencial_admin
password="$adminPassword"
"@
    Set-Content -Path $adminCnf -Value $adminCnfContent -Encoding UTF8
    icacls $adminCnf /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null

    # 5. Execução de Migrations e Otimização
    Set-BootstrapState "RUNNING_MIGRATIONS"
    & $PhpExe (Join-Path $BaseDir "artisan") key:generate --force
    & $PhpExe (Join-Path $BaseDir "artisan") migrate --force

    Set-BootstrapState "FINALIZING_CACHE"
    & $PhpExe (Join-Path $BaseDir "artisan") config:clear
    & $PhpExe (Join-Path $BaseDir "artisan") route:clear
    & $PhpExe (Join-Path $BaseDir "artisan") view:clear

    Set-BootstrapState "READY" @{
        db_port = $dbPort
        web_port = $webPort
        initialized_at = (Get-Date).ToString("o")
    }

    Write-Host "==========================================================" -ForegroundColor Green
    Write-Host "  Inicialização concluída com sucesso! Sistema pronto." -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green
} finally {
    # Desliga MySQL temporário
    if ($mysqlProcess -and -not $mysqlProcess.HasExited) {
        & $MysqlAdminExe --defaults-file=$adminCnf shutdown 2>$null
        $mysqlProcess.WaitForExit(10000)
        if (-not $mysqlProcess.HasExited) {
            Stop-Process -Id $mysqlProcess.Id -Force
        }
    }
}
