[CmdletBinding()]
param(
    [string]$BaseDir = "",
    [switch]$Auto
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($BaseDir)) {
    $BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
} else {
    $BaseDir = $BaseDir.Trim('"', "'").TrimEnd('\', '/')
    $BaseDir = [System.IO.Path]::GetFullPath($BaseDir)
}

$EnvFile = Join-Path $BaseDir ".env"
$RuntimeMysql = Join-Path $BaseDir "runtime\mysql"
$MysqldExe = Join-Path $RuntimeMysql "bin\mysqld.exe"
$MysqlAdminExe = Join-Path $RuntimeMysql "bin\mysqladmin.exe"
$PhpExe = Join-Path $BaseDir "runtime\php\php.exe"
$DataDir = Join-Path $BaseDir "data\mysql"
$AdminCnf = Join-Path $BaseDir "storage\app\.mysql-maintenance.cnf"

if (-not (Test-Path -LiteralPath $PhpExe)) {
    $PhpExe = "php"
}

$dbPort = 3307
if (Test-Path -LiteralPath $EnvFile) {
    $m = Select-String -Path $EnvFile -Pattern "^DB_PORT=(\d+)"
    if ($m) { $dbPort = [int]$m.Matches[0].Groups[1].Value }
}

function Test-PortOpen([int]$Port) {
    try {
        $tcp = [System.Net.Sockets.TcpClient]::new()
        $async = $tcp.BeginConnect("127.0.0.1", $Port, $null, $null)
        $open = $async.AsyncWaitHandle.WaitOne(500) -and $tcp.Connected
        $tcp.Close()
        return $open
    } catch {
        return $false
    }
}

$startedTempMysql = $false
$tempMysqlProc = $null

try {
    if (-not (Test-PortOpen $dbPort) -and (Test-Path -LiteralPath $MysqldExe) -and (Test-Path -LiteralPath $DataDir)) {
        if (-not $Auto) {
            Write-Host "Iniciando MySQL temporariamente para realizacao do backup..." -ForegroundColor Yellow
        }
        $myIni = Join-Path $RuntimeMysql "my.ini"
        $args = @("--defaults-file=$myIni", "--basedir=$RuntimeMysql", "--port=$dbPort", "--bind-address=127.0.0.1", "--mysqlx=OFF", "--datadir=$DataDir", "--console")
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $MysqldExe
        $psi.Arguments = ($args -join " ")
        $psi.WorkingDirectory = $BaseDir
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $tempMysqlProc = [System.Diagnostics.Process]::Start($psi)
        $startedTempMysql = $true

        $deadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $deadline) {
            if (Test-PortOpen $dbPort) { break }
            Start-Sleep -Milliseconds 500
        }
    }

    $artisan = Join-Path $BaseDir "artisan"
    if ($Auto) {
        & $PhpExe $artisan backup:run --auto
    } else {
        & $PhpExe $artisan backup:run
    }
    exit $LASTEXITCODE
} finally {
    if ($startedTempMysql -and $tempMysqlProc -and -not $tempMysqlProc.HasExited) {
        if (Test-Path -LiteralPath $AdminCnf) {
            & $MysqlAdminExe "--defaults-file=$AdminCnf" shutdown 2>$null | Out-Null
        } else {
            & $MysqlAdminExe -u root -h 127.0.0.1 -P $dbPort shutdown 2>$null | Out-Null
        }
        if (-not $tempMysqlProc.WaitForExit(15000)) {
            Stop-Process -Id $tempMysqlProc.Id -Force -ErrorAction SilentlyContinue
        }
    }
}
