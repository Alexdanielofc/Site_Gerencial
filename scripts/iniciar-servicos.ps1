<#
.SYNOPSIS
    Gerenciador de Execucao Portatil do Site Gerencial
.DESCRIPTION
    Executa verificacoes pre-voo (disco, caminhos longos, pendrive, VC++ Runtime),
    gerencia o lock de instancia atomica com recuperacao de stale lock,
    inicia MySQL e Web server via Start-Process estruturado com validacao de prontidao real.
#>

[CmdletBinding()]
param(
    [string]$BaseDir = "",
    [switch]$NoBrowser
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($BaseDir)) {
    $BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
} else {
    $BaseDir = $BaseDir.Trim('"', "'").TrimEnd('\', '/')
    $BaseDir = [System.IO.Path]::GetFullPath($BaseDir)
}

$LockFile = Join-Path $BaseDir "storage\framework\locks\instance.lock"
$PidDir = Join-Path $BaseDir "storage\framework\pids"
$MysqlPidFile = Join-Path $PidDir "mysql.pid"
$WebPidFile = Join-Path $PidDir "web.pid"
$EnvFile = Join-Path $BaseDir ".env"
$RuntimeMysql = Join-Path $BaseDir "runtime\mysql"
$RuntimePhp = Join-Path $BaseDir "runtime\php"
$MysqldExe = Join-Path $RuntimeMysql "bin\mysqld.exe"
$PhpExe = Join-Path $RuntimePhp "php.exe"

# Se qualquer etapa da inicializacao falhar, desfaz o que ja foi iniciado (sem deixar processos orfaos)
$mysqlProcess = $null
$webProcess = $null
$AdminCnfFile = Join-Path $BaseDir "storage\app\.mysql-maintenance.cnf"
trap {
    $err = $_
    Get-CimInstance Win32_Process -Filter "Name='php.exe'" | Where-Object { $_.ExecutablePath -ieq $PhpExe } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($mysqlProcess -and -not $mysqlProcess.HasExited) {
        $mysqladminExe = Join-Path $RuntimeMysql "bin\mysqladmin.exe"
        if (Test-Path -LiteralPath $AdminCnfFile) { & $mysqladminExe "--defaults-file=$AdminCnfFile" shutdown 2>$null | Out-Null }
        if (-not $mysqlProcess.WaitForExit(20000)) { Stop-Process -Id $mysqlProcess.Id -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item -Force $MysqlPidFile, $WebPidFile -ErrorAction SilentlyContinue
    Write-Host ("ERRO: " + $err.Exception.Message) -ForegroundColor Red
    exit 1
}

# ==============================================================================
# 1. VERIFICACOES PRE-VOO
# ==============================================================================
function Run-PreflightChecks() {
    Write-Host "Executando verificacoes de ambiente..." -ForegroundColor Cyan

    # A. Validacao de Runtimes Portateis Obrigatorios
    if (-not (Test-Path $MysqldExe)) {
        throw "ERRO CRITICO: Executavel do MySQL nao encontrado em: $MysqldExe. Certifique-se de que a pasta runtime/mysql existe."
    }
    if (-not (Test-Path $PhpExe)) {
        throw "ERRO CRITICO: Executavel do PHP nao encontrado em: $PhpExe. Certifique-se de que a pasta runtime/php existe."
    }

    # B. Caminho longo
    if ($BaseDir.Length -gt 200) {
        Write-Warning "[AVISO] O caminho de instalacao e muito longo ($($BaseDir.Length) caracteres). Recomenda-se usar pastas curtas como C:\SiteGerencial."
    }

    # C. Tipo de unidade e espaco em disco
    $driveLetter = [System.IO.Path]::GetPathRoot($BaseDir)
    try {
        $drive = Get-WmiObject -Class Win32_LogicalDisk -Filter "DeviceID='$($driveLetter.TrimEnd('\'))'"
        if ($drive.DriveType -eq 2) {
            Write-Warning "[AVISO] O sistema esta rodando em uma unidade removivel (pendrive/cartao). Para melhor desempenho e confiabilidade do banco de dados, copie para um disco local (SSD/HD)."
        }
        $freeSpaceGB = [math]::Round($drive.FreeSpace / 1GB, 2)
        if ($freeSpaceGB -lt 1.5) {
            Write-Warning "[AVISO] Espaco livre em disco muito baixo: $freeSpaceGB GB. O sistema recomenda pelo menos 2.0 GB para operacoes seguras de backup e banco."
        }
    } catch {}

    # D. Verificacao e Auto-Instalacao do Visual C++ Redistributable
    $vcDll = Join-Path $env:SystemRoot "System32\vcruntime140.dll"
    if (-not (Test-Path $vcDll)) {
        Write-Warning "Biblioteca Visual C++ Runtime nao detectada no Windows."
        $vcInstaller = Join-Path $BaseDir "runtime\vc_redist.x64.exe"
        if (Test-Path $vcInstaller) {
            Write-Host "Instalando Visual C++ Redistributable automaticamente..." -ForegroundColor Yellow
            $p = Start-Process -FilePath $vcInstaller -ArgumentList "/install", "/passive", "/norestart" -Wait -PassThru
            if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010) {
                Write-Host "Visual C++ Runtime instalado com sucesso!" -ForegroundColor Green
            } else {
                Write-Warning "Instalador retornou codigo: $($p.ExitCode). Se os processos falharem, execute runtime\vc_redist.x64.exe manualmente."
            }
        } else {
            Write-Warning "Caso os executaveis nao iniciem, instale o Microsoft Visual C++ 2015-2022 Redistributable x64."
        }
    }
}

# ==============================================================================
# 2. GESTAO DE LOCK E RECUPERACAO DE STALE LOCK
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

            if ($mysqlRunning -and $webRunning) {
                Write-Host "O Site Gerencial ja esta em execucao (MySQL PID: $mysqlPid, Web PID: $webPid)." -ForegroundColor Green
                Write-Host "Abrindo o sistema no navegador em http://127.0.0.1:$($lockData.bound_web_port)..." -ForegroundColor Cyan
                if (-not $NoBrowser) {
                    Start-Process "http://127.0.0.1:$($lockData.bound_web_port)"
                }
                exit 0
            }

            if ($mysqlRunning -or $webRunning) {
                Write-Host "[RECUPERACAO] Estado parcial detectado. Reiniciando servicos de forma limpa..." -ForegroundColor Yellow
                & "$PSScriptRoot\parar-servicos.ps1" -BaseDir $BaseDir
            } else {
                Write-Host "[RECUPERACAO] Stale lock detectado de execucao anterior interrompida. Limpando lock antigo..." -ForegroundColor Yellow
                Remove-Item -Force $LockFile -ErrorAction SilentlyContinue
            }
        } catch {
            if ($_.Exception.Message -match "em execucao") {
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
# 4. ESPERAR DISPONIBILIDADE
# ==============================================================================
function Wait-Port([int]$Port, [int]$TimeoutSeconds = 30) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $tcp = [System.Net.Sockets.TcpClient]::new()
            $async = $tcp.BeginConnect("127.0.0.1", $Port, $null, $null)
            if ($async.AsyncWaitHandle.WaitOne(500) -and $tcp.Connected) {
                $tcp.Close()
                return $true
            }
            $tcp.Close()
        } catch {}
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Wait-Http([int]$Port, [int]$TimeoutSeconds = 30) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $url = "http://127.0.0.1:$Port"
    while ((Get-Date) -lt $deadline) {
        try {
            $req = [System.Net.WebRequest]::Create($url)
            $req.Timeout = 1500
            $res = $req.GetResponse()
            $res.Close()
            return $true
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $_.Exception.Response.Close()
                return $true
            }
        } catch {}
        Start-Sleep -Milliseconds 500
    }
    return $false
}

# ==============================================================================
# 5. EXECUCAO
# ==============================================================================
Run-PreflightChecks
Check-And-Acquire-Lock

if (-not (Test-Path $PidDir)) {
    New-Item -ItemType Directory -Path $PidDir -Force | Out-Null
}

$dbPort = Get-EnvPort "DB_PORT" 3307
$webPort = Get-EnvPort "APP_PORT" 8000

Write-Host "Portas configuradas: MySQL=$dbPort | Web=$webPort" -ForegroundColor Cyan

# A. Iniciar MySQL Portatil
$myIni = Join-Path $RuntimeMysql "my.ini"
if (-not (Test-Path $myIni)) {
    $myIni = Join-Path $RuntimeMysql "my-default.ini"
}
$dataDir = Join-Path $BaseDir "data\mysql"

$mysqlArgs = @(
    "--defaults-file=$myIni",
    "--port=$dbPort",
    "--bind-address=127.0.0.1",
    "--mysqlx=OFF",
    "--basedir=$RuntimeMysql",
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

# Aguardar disponibilidade real da porta do MySQL
Write-Host "Aguardando inicializacao do banco de dados..." -ForegroundColor Yellow
$mysqlReady = Wait-Port $dbPort 30
if (-not $mysqlReady) {
    if ($mysqlProcess -and -not $mysqlProcess.HasExited) { Stop-Process -Id $mysqlProcess.Id -Force }
    throw "ERRO CRITICO: O servidor MySQL nao iniciou na porta $dbPort apos 30 segundos."
}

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

# Aguardar resposta HTTP real do Laravel
Write-Host "Aguardando resposta do servidor web..." -ForegroundColor Yellow
$webReady = Wait-Http $webPort 30
if (-not $webReady) {
    if ($webProcess -and -not $webProcess.HasExited) { Stop-Process -Id $webProcess.Id -Force }
    throw "ERRO CRITICO: A aplicacao web nao respondeu em http://127.0.0.1:$webPort apos 30 segundos."
}

# C. Gravar Lock de Instancia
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
if (-not $NoBrowser) {
    Start-Process "http://127.0.0.1:$webPort"
}
