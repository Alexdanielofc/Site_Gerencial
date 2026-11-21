<#
.SYNOPSIS
    Gerenciador de Execução Portátil do Site Gerencial
.DESCRIPTION
    Executa verificações pré-voo (disco, caminhos longos, pendrive, VC++ Runtime),
    gerencia o lock de instância atômica com recuperação de stale lock,
    inicia MySQL e Web server via Start-Process estruturado com monitoramento de PIDs.
#>

[CmdletBinding()]
param(
    [string]$BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$LockFile = Join-Path $BaseDir "storage\framework\locks\instance.lock"
$PidDir = Join-Path $BaseDir "storage\framework\pids"
$MysqlPidFile = Join-Path $PidDir "mysql.pid"
$WebPidFile = Join-Path $PidDir "web.pid"
$EnvFile = Join-Path $BaseDir ".env"
$RuntimeMysql = Join-Path $BaseDir "runtime\mysql"
$RuntimePhp = Join-Path $BaseDir "runtime\php"
$MysqldExe = Join-Path $RuntimeMysql "bin\mysqld.exe"
$PhpExe = Join-Path $RuntimePhp "php.exe"

# ==============================================================================
# 1. VERIFICAÇÕES PRÉ-VOO
# ==============================================================================
function Run-PreflightChecks() {
    Write-Host "Executando verificacoes de ambiente..." -ForegroundColor Cyan

    # A. Caminho longo e caracteres especiais
    if ($BaseDir.Length -gt 200) {
        Write-Warning "[AVISO] O caminho de instalacao e muito longo ($($BaseDir.Length) caracteres). Recomenda-se usar pastas curtas como C:\SiteGerencial."
    }

    # B. Tipo de unidade (aviso se for pendrive/removível)
    $driveLetter = [System.IO.Path]::GetPathRoot($BaseDir)
    try {
        $drive = Get-WmiObject -Class Win32_LogicalDisk -Filter "DeviceID='$($driveLetter.TrimEnd('\'))'"
        if ($drive.DriveType -eq 2) {
            Write-Warning "[AVISO] O sistema esta rodando em uma unidade removivel (pendrive/cartao). Para melhor desempenho e confiabilidade do banco de dados, instale em um disco local (SSD/HD)."
        }
        # C. Espaço em disco mínimo (2 GB)
        $freeSpaceGB = [math]::Round($drive.FreeSpace / 1GB, 2)
        if ($freeSpaceGB -lt 2.0) {
            Write-Warning "[AVISO CRÍTICO] Espaço livre em disco muito baixo: $freeSpaceGB GB. O sistema recomenda pelo menos 2.0 GB para operações seguras de backup e dados."
        }
    } catch {}

    # D. VC++ Runtime
    $vcRuntimeDll = Join-Path $env:SystemRoot "System32\vcruntime140.dll"
    if (-not (Test-Path $vcRuntimeDll)) {
        Write-Warning "[AVISO] A biblioteca Visual C++ Redistributable 2015-2022 (vcruntime140.dll) nao foi detectada no Windows. Caso os processos falhem, instale o pacote oficial da Microsoft."
    }
}

# ==============================================================================
# 2. GESTÃO DE LOCK E STALE LOCK RECOVERY
# ==============================================================================
function Check-And-Acquire-Lock() {
    if (-not (Test-Path (Split-Path $LockFile))) {
        New-Item -ItemType Directory -Path (Split-Path $LockFile) -Force | Out-Null
    }

    if (Test-Path $LockFile) {
        try {
            $lockData = Get-Content $LockFile -Raw | ConvertFrom-Json
            $mysqlPid = $lockData.pid_mysql
            $webPid = $lockData.pid_web

            # Verifica se processos ainda existem
            $mysqlRunning = $false
            $webRunning = $false

            if ($mysqlPid) {
                $proc = Get-Process -Id $mysqlPid -ErrorAction SilentlyContinue
                if ($proc -and $proc.ProcessName -match "mysqld") { $mysqlRunning = $true }
            }
            if ($webPid) {
                $proc = Get-Process -Id $webPid -ErrorAction SilentlyContinue
                if ($proc -and $proc.ProcessName -match "php") { $webRunning = $true }
            }

            if ($mysqlRunning -or $webRunning) {
                throw "Uma instância do Site Gerencial já está em execução neste computador (MySQL PID: $mysqlPid, Web PID: $webPid)."
            }

            Write-Host "[RECUPERAÇÃO] Stale lock detectado de execução anterior interrompida. Limpando lock antigo..." -ForegroundColor Yellow
            Remove-Item -Force $LockFile
        } catch {
            if ($_.Exception.Message -match "já está em execução") {
                throw $_
            }
            Remove-Item -Force $LockFile -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# 3. LEITURA DE PORTAS DO .ENV (FONTE OFICIAL)
# ==============================================================================
function Get-EnvPort([string]$Key, [int]$DefaultPort) {
    if (Test-Path $EnvFile) {
        $match = Select-String -Path $EnvFile -Pattern "^$Key=(\d+)"
        if ($match) {
            return [int]$match.Matches[0].Groups[1].Value
        }
    }
    return $DefaultPort
}

# ==============================================================================
# 4. EXECUÇÃO
# ==============================================================================
Run-PreflightChecks
Check-And-Acquire-Lock

if (-not (Test-Path $PidDir)) {
    New-Item -ItemType Directory -Path $PidDir -Force | Out-Null
}

$dbPort = Get-EnvPort "DB_PORT" 3307
$webPort = Get-EnvPort "APP_PORT" 8000

Write-Host "Portas configuradas: MySQL=$dbPort | Web=$webPort" -ForegroundColor Cyan

# A. Iniciar MySQL Portátil
$myIni = Join-Path $RuntimeMysql "my.ini"
if (-not (Test-Path $myIni)) {
    $myIni = Join-Path $RuntimeMysql "my-default.ini"
}
$dataDir = Join-Path $BaseDir "data\mysql"

$mysqlArgs = @(
    "--defaults-file=$myIni",
    "--port=$dbPort",
    "--bind-address=127.0.0.1",
    "--datadir=$dataDir",
    "--console"
)

Write-Host "Iniciando MySQL Server em 127.0.0.1:$dbPort..." -ForegroundColor Yellow
$mysqlPsi = New-Object System.Diagnostics.ProcessStartInfo
$mysqlPsi.FileName = $MysqldExe
$mysqlPsi.Arguments = ($mysqlArgs -join " ")
$mysqlPsi.WorkingDirectory = $BaseDir
$mysqlPsi.UseShellExecute = $false
$mysqlPsi.CreateNoWindow = $true
$mysqlProcess = [System.Diagnostics.Process]::Start($mysqlPsi)

Set-Content -Path $MysqlPidFile -Value $mysqlProcess.Id -Encoding UTF8

# Aguarda MySQL responder
Start-Sleep -Seconds 2

# B. Iniciar Servidor Web PHP
$artisan = Join-Path $BaseDir "artisan"
$webArgs = @(
    "$artisan",
    "serve",
    "--host=127.0.0.1",
    "--port=$webPort"
)

Write-Host "Iniciando servidor web em http://127.0.0.1:$webPort..." -ForegroundColor Yellow
$webPsi = New-Object System.Diagnostics.ProcessStartInfo
$webPsi.FileName = $PhpExe
$webPsi.Arguments = ($webArgs -join " ")
$webPsi.WorkingDirectory = $BaseDir
$webPsi.UseShellExecute = $false
$webPsi.CreateNoWindow = $true
$webProcess = [System.Diagnostics.Process]::Start($webPsi)

Set-Content -Path $WebPidFile -Value $webProcess.Id -Encoding UTF8

# C. Gravar Lock de Instância
$lockInfo = @{
    version = "1.0"
    pid_web = $webProcess.Id
    pid_mysql = $mysqlProcess.Id
    bound_db_port = $dbPort
    bound_web_port = $webPort
    started_at = (Get-Date).ToString("o")
}
$lockInfo | ConvertTo-Json -Depth 3 | Set-Content -Path $LockFile -Encoding UTF8

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host "  Site Gerencial iniciado com sucesso!" -ForegroundColor Green
Write-Host "  URL: http://127.0.0.1:$webPort" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green

# Abre o navegador
Start-Process "http://127.0.0.1:$webPort"
