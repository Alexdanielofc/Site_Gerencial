<#
.SYNOPSIS
    Script de Bootstrap e Inicializacao FSM (Maquina de Estados Finitos)
.DESCRIPTION
    Executa a inicializacao limpa do MySQL portatil, criacao do banco de dados,
    usuarios com privilegios restritos, geracao segura de credenciais aleatorias,
    criacao do .env com permissoes restritas e execucao das migrations.
#>

[CmdletBinding()]
param(
    [string]$BaseDir = ""
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($BaseDir)) {
    $BaseDir = (Resolve-Path "$PSScriptRoot\..").Path
} else {
    $BaseDir = $BaseDir.Trim('"', "'").TrimEnd('\', '/')
    $BaseDir = [System.IO.Path]::GetFullPath($BaseDir)
}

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
# VISUAL C++ RUNTIME (necessario para mysqld.exe e php.exe)
# ==============================================================================
function Test-VcRuntime() {
    $required = @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll", "msvcp140_atomic_wait.dll")
    foreach ($dll in $required) {
        $local = Join-Path $RuntimeMysql "bin\$dll"
        $system = Join-Path $env:SystemRoot "System32\$dll"
        if (-not (Test-Path -LiteralPath $local) -and -not (Test-Path -LiteralPath $system)) {
            return $false
        }
    }
    return $true
}

if (-not (Test-VcRuntime)) {
    Write-Warning "Visual C++ Runtime nao encontrado. Tentando instalar o redistribuivel oficial incluido no pacote..."
    $vcInstaller = Join-Path $BaseDir "runtime\vc_redist.x64.exe"
    if (-not (Test-Path -LiteralPath $vcInstaller)) {
        throw "Visual C++ Runtime ausente e instalador nao encontrado em: $vcInstaller. Instale o Microsoft Visual C++ 2015-2022 Redistributable x64 e tente novamente."
    }
    $vcProc = Start-Process -FilePath $vcInstaller -ArgumentList @("/install", "/quiet", "/norestart") -Wait -PassThru
    if ($vcProc.ExitCode -ne 0 -and $vcProc.ExitCode -ne 3010 -and $vcProc.ExitCode -ne 1638) {
        throw "Falha ao instalar o Visual C++ Runtime (ExitCode: $($vcProc.ExitCode)). Execute runtime\vc_redist.x64.exe manualmente como Administrador."
    }
    Write-Host "Visual C++ Runtime instalado com sucesso." -ForegroundColor Green
}

# Validar existencia dos runtimes
if (-not (Test-Path -LiteralPath $MysqldExe)) {
    throw "Executavel MySQL nao encontrado em: $MysqldExe. Certifique-se de que o runtime portatil foi extraido."
}
if (-not (Test-Path -LiteralPath $PhpExe)) {
    throw "Executavel PHP nao encontrado em: $PhpExe. Certifique-se de que o runtime portatil foi extraido."
}

# ==============================================================================
# FUNCOES DE ESTADO ATOMICO
# ==============================================================================
function Set-BootstrapState([string]$State, [hashtable]$Details = @{}) {
    $parent = Split-Path $StateFile -Parent
    if (-not (Test-Path $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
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
# ALOCACAO DE PORTA ATOMICA CONTRA CONCORRENCIA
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
# GERACAO SEGURA DE SENHA CRIPTOGRAFICA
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
# AGUARDAR DISPONIBILIDADE DO MYSQL
# ==============================================================================
function Wait-For-Mysql([int]$Port, [int]$TimeoutSeconds = 30) {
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

# ==============================================================================
# FLUXO PRINCIPAL DE BOOTSTRAP
# ==============================================================================
Write-Host "Iniciando processo de inicializacao do Site Gerencial..." -ForegroundColor Green
$currentState = Get-BootstrapState

if ($currentState -eq "READY" -and (Test-Path $EnvFile) -and (Test-Path $DataDir)) {
    Write-Host "Ambiente ja inicializado e pronto para uso." -ForegroundColor Green
    exit 0
}

# Se o estado for incompleto, limpa para recuperacao limpa e previsivel
if ($currentState -ne "UNINITIALIZED" -and $currentState -ne "READY") {
    Write-Warning "Estado anterior incompleto ou interrompido ($currentState). Iniciando recuperacao..."
    if (Test-Path $DataDir) {
        Remove-Item -Recurse -Force $DataDir -ErrorAction SilentlyContinue
    }
}

# 1. Reserva de portas
$dbReservation = Find-And-Reserve-FreePort 3307 3330
$webReservation = Find-And-Reserve-FreePort 8000 8050
$dbPort = $dbReservation.Port
$webPort = $webReservation.Port

Write-Host "Portas reservadas: MySQL=$dbPort, Web=$webPort" -ForegroundColor Yellow

# Libera os listeners milissegundos antes do bind do MySQL
$dbReservation.Listener.Stop()
$webReservation.Listener.Stop()

# 2. Inicializacao do Data Directory do MySQL
if (-not (Test-Path $DataDir)) {
    Set-BootstrapState "INITIALIZING_DATA_DIR" @{ port = $dbPort }
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

    Write-Host "Inicializando banco de dados MySQL portatil..." -ForegroundColor Yellow
    $initArgs = @("--no-defaults", "--initialize-insecure", "--basedir=$RuntimeMysql", "--datadir=$DataDir", "--console")
    $p = Start-Process -FilePath $MysqldExe -ArgumentList $initArgs -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        Set-BootstrapState "RECOVERY_REQUIRED" @{ error = "Falha ao inicializar datadir do MySQL (Exit: $($p.ExitCode))" }
        throw "Falha ao inicializar o diretorio de dados do MySQL (ExitCode: $($p.ExitCode))."
    }
}

# 3. Provisionamento de Usuarios e Banco de Dados
Set-BootstrapState "PROVISIONING_DATABASE" @{ port = $dbPort }

# Sobe MySQL temporario
$myIni = Join-Path $RuntimeMysql "my.ini"
if (-not (Test-Path $myIni)) {
    $myIni = Join-Path $RuntimeMysql "my-default.ini"
}

$serverArgs = @("--defaults-file=$myIni", "--basedir=$RuntimeMysql", "--port=$dbPort", "--bind-address=127.0.0.1", "--mysqlx=OFF", "--datadir=$DataDir", "--console")
$mysqlProcess = Start-Process -FilePath $MysqldExe -ArgumentList $serverArgs -NoNewWindow -PassThru

# Aguardar ativamente a disponibilidade do MySQL
$mysqlReady = Wait-For-Mysql $dbPort 30
if (-not $mysqlReady) {
    if ($mysqlProcess -and -not $mysqlProcess.HasExited) { Stop-Process -Id $mysqlProcess.Id -Force }
    Set-BootstrapState "RECOVERY_REQUIRED" @{ error = "MySQL temporario nao respondeu na porta $dbPort." }
    throw "O servidor MySQL nao respondeu na porta $dbPort apos 30 segundos."
}

$adminCnf = Join-Path $BaseDir "storage\app\.mysql-maintenance.cnf"

try {
    $appPassword = Generate-SecurePassword 32
    $adminPassword = Generate-SecurePassword 32

    # Script SQL de provisionamento
    $sqlCommands = @"
CREATE DATABASE IF NOT EXISTS site_gerencial CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Usuario da aplicacao (apenas DML/DDL no banco da aplicacao, sem privilegios globais ou de desligamento)
CREATE USER IF NOT EXISTS 'site_gerencial_app'@'127.0.0.1' IDENTIFIED BY '$appPassword';
ALTER USER 'site_gerencial_app'@'127.0.0.1' IDENTIFIED BY '$appPassword';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, INDEX, ALTER, CREATE TEMPORARY TABLES, LOCK TABLES, EXECUTE, CREATE VIEW, SHOW VIEW, CREATE ROUTINE, ALTER ROUTINE, TRIGGER ON site_gerencial.* TO 'site_gerencial_app'@'127.0.0.1';

-- Usuario administrativo de manutencao local (desligamento limpo e dump)
CREATE USER IF NOT EXISTS 'site_gerencial_admin'@'127.0.0.1' IDENTIFIED BY '$adminPassword';
ALTER USER 'site_gerencial_admin'@'127.0.0.1' IDENTIFIED BY '$adminPassword';
GRANT SHUTDOWN, PROCESS, RELOAD, LOCK TABLES, SHOW VIEW, EVENT, TRIGGER ON *.* TO 'site_gerencial_admin'@'127.0.0.1';
GRANT ALL PRIVILEGES ON site_gerencial.* TO 'site_gerencial_admin'@'127.0.0.1';

FLUSH PRIVILEGES;
"@
    $sqlTmp = Join-Path $BaseDir "storage\app\.init_provision.sql"
    [System.IO.File]::WriteAllText($sqlTmp, $sqlCommands, (New-Object System.Text.UTF8Encoding $false))

    $sqlProc = Start-Process -FilePath $MysqlExe -ArgumentList @("--host=127.0.0.1", "--port=$dbPort", "--user=root") -RedirectStandardInput $sqlTmp -NoNewWindow -Wait -PassThru
    Remove-Item -Force $sqlTmp -ErrorAction SilentlyContinue

    if ($sqlProc.ExitCode -ne 0) {
        throw "Erro ao aplicar SQL de provisionamento de usuarios (ExitCode: $($sqlProc.ExitCode))."
    }

    # 4. Geracao do .env
    Set-BootstrapState "GENERATING_ENVIRONMENT"
    # Sempre parte do modelo limpo: as credenciais do banco recem-criado precisam ser consistentes com o .env
    Copy-Item -Path $EnvExample -Destination $EnvFile -Force

    # Gera senha aleatoria legivel exclusiva desta instalacao para restauracao de backups
    function Generate-RestorePassword() {
        $alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
        $bytes = [byte[]]::new(8)
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($bytes)
        $p1 = ""
        $p2 = ""
        for ($i = 0; $i -lt 4; $i++) { $p1 += $alphabet[$bytes[$i] % $alphabet.Length] }
        for ($i = 4; $i -lt 8; $i++) { $p2 += $alphabet[$bytes[$i] % $alphabet.Length] }
        return "SG-$p1-$p2"
    }

    $restorePlainPassword = Generate-RestorePassword
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    $hashBytes = $sha256.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($restorePlainPassword))
    $restorePasswordHash = ([System.BitConverter]::ToString($hashBytes)).Replace("-", "").ToLowerInvariant()

    # Atualiza configuracoes no .env
    $envContent = Get-Content $EnvFile -Raw
    function Set-EnvValue([string]$Content, [string]$Key, [string]$Value) {
        $pattern = "(?m)^[ \t]*#?[ \t]*$([regex]::Escape($Key))=.*\r?$"
        $line = "$Key=$Value"
        if ($Content -match $pattern) {
            return ([regex]::new($pattern)).Replace($Content, $line.Replace('$', '$$'), 1)
        }
        return ($Content.TrimEnd() + "`r`n" + $line + "`r`n")
    }
    $envContent = Set-EnvValue $envContent "APP_NAME" '"Site Gerencial"'
    $envContent = Set-EnvValue $envContent "APP_ENV" "production"
    $envContent = Set-EnvValue $envContent "APP_DEBUG" "false"
    $envContent = Set-EnvValue $envContent "LOG_LEVEL" "warning"
    $envContent = Set-EnvValue $envContent "APP_URL" "http://127.0.0.1:$webPort"
    $envContent = Set-EnvValue $envContent "APP_PORT" "$webPort"
    $envContent = Set-EnvValue $envContent "DB_CONNECTION" "mysql"
    $envContent = Set-EnvValue $envContent "DB_HOST" "127.0.0.1"
    $envContent = Set-EnvValue $envContent "DB_PORT" "$dbPort"
    $envContent = Set-EnvValue $envContent "DB_DATABASE" "site_gerencial"
    $envContent = Set-EnvValue $envContent "DB_USERNAME" "site_gerencial_app"
    $envContent = Set-EnvValue $envContent "DB_PASSWORD" ('"' + $appPassword + '"')
    $envContent = Set-EnvValue $envContent "BACKUP_RESTORE_ENABLED" "true"
    $envContent = Set-EnvValue $envContent "BACKUP_RESTORE_PASSWORD_HASH" $restorePasswordHash
    [System.IO.File]::WriteAllText($EnvFile, $envContent, (New-Object System.Text.UTF8Encoding $false))

    # Restringe permissao NTFS no .env
    try { icacls $EnvFile /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null } catch {}

    # Arquivo de credenciais de manutencao administrativa
    $adminCnfContent = @"
[client]
host=127.0.0.1
port=$dbPort
user=site_gerencial_admin
password="$adminPassword"
"@
    [System.IO.File]::WriteAllText($adminCnf, $adminCnfContent, (New-Object System.Text.UTF8Encoding $false))
    try { icacls $adminCnf /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null } catch {}

    # 5. Execucao de Migrations e Otimizacao
    Set-BootstrapState "RUNNING_MIGRATIONS"
    
    $keyProc = Start-Process -FilePath $PhpExe -ArgumentList @((Join-Path $BaseDir "artisan"), "key:generate", "--force") -NoNewWindow -Wait -PassThru
    if ($keyProc.ExitCode -ne 0) {
        throw "Falha ao gerar APP_KEY via artisan key:generate (ExitCode: $($keyProc.ExitCode))."
    }

    $migProc = Start-Process -FilePath $PhpExe -ArgumentList @((Join-Path $BaseDir "artisan"), "migrate", "--force") -NoNewWindow -Wait -PassThru
    if ($migProc.ExitCode -ne 0) {
        throw "Falha ao executar migrations via artisan migrate (ExitCode: $($migProc.ExitCode))."
    }

    Set-BootstrapState "FINALIZING_CACHE"
    & $PhpExe (Join-Path $BaseDir "artisan") config:clear | Out-Null
    & $PhpExe (Join-Path $BaseDir "artisan") route:clear | Out-Null
    & $PhpExe (Join-Path $BaseDir "artisan") view:clear | Out-Null

    # 6. Agendar Backup Automatico Diario as 20:00 e inicializar backup-settings.json
    try {
        Write-Host "Configurando agendamento automatico de backup diario (20:00)..." -ForegroundColor Cyan
        $agendarScript = Join-Path $BaseDir "scripts\agendar-backup.ps1"
        if (Test-Path -LiteralPath $agendarScript) {
            & $agendarScript -Horario "20:00" -ProjectDir $BaseDir | Out-Null
        }
        $settingsFile = Join-Path $BaseDir "storage\app\backup-settings.json"
        $initialSettings = @{
            primary_backup_path = $null
            schedule_time = "20:00"
            schedule_active = $true
            extra_destination_path = $null
            last_test_at = $null
            last_test_status = $null
            last_test_message = $null
            last_copy_at = $null
            last_copy_status = $null
            last_copy_message = $null
        } | ConvertTo-Json -Depth 3
        [System.IO.File]::WriteAllText($settingsFile, $initialSettings, (New-Object System.Text.UTF8Encoding $false))
    } catch {
        Write-Warning "Nao foi possivel registrar o agendamento automatico no Windows Task Scheduler agora. Voce pode ativa-lo na Central de Backup."
    }

    Set-BootstrapState "READY" @{
        db_port = $dbPort
        web_port = $webPort
        initialized_at = (Get-Date).ToString("o")
    }

    # Registra status da senha de restauracao (sem guardar a senha)
    $winUser = $env:USERNAME
    if ([string]::IsNullOrWhiteSpace($winUser)) {
        try { $winUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { $winUser = "instalador" }
    }
    $nowBr = (Get-Date).ToString("dd/MM/yyyy 'as' HH:mm")
    $pwdStatusFile = Join-Path $BaseDir "storage\app\backup-password-status.json"
    $pwdStatusJson = @{
        updated_at = $nowBr
        updated_by = $winUser
        action = "gerada na primeira execucao"
    } | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($pwdStatusFile, $pwdStatusJson, (New-Object System.Text.UTF8Encoding $false))

    # Gera ficha-do-cliente.txt na raiz com a senha inicial gerada
    $fichaFile = Join-Path $BaseDir "ficha-do-cliente.txt"
    $fichaContent = @"
======================================================================
            FICHA DE INSTALACAO - SITE GERENCIAL
======================================================================
Data da instalacao: $nowBr
Pasta do sistema:   $BaseDir
URL de acesso:      http://127.0.0.1:$webPort
Porta MySQL local:  $dbPort

----------------------------------------------------------------------
SENHA DE AUTORIZACAO PARA RESTAURACAO DE BACKUPS:

    $restorePlainPassword

----------------------------------------------------------------------
ATENCAO TECNICO / RESPONSAVEL:
1. Esta senha e exclusiva desta instalacao e foi salva apenas como
   hash criptografico no sistema (nao pode ser consultada depois).
2. Anote esta senha nos registros do cliente ou gerenciador de senhas
   e APAGUE este arquivo (ficha-do-cliente.txt) em seguida.
3. Caso a senha seja perdida no futuro, execute:
   ferramentas\redefinir-senha-restauracao.bat
======================================================================
"@
    [System.IO.File]::WriteAllText($fichaFile, $fichaContent, (New-Object System.Text.UTF8Encoding $false))

    Write-Host "==========================================================" -ForegroundColor Green
    Write-Host "  Inicializacao concluida com sucesso! Sistema pronto." -ForegroundColor Green
    Write-Host "  SENHA DE RESTAURACAO GERADA: $restorePlainPassword" -ForegroundColor Yellow
    Write-Host "  (Salva em ficha-do-cliente.txt - anote e apague o arquivo)" -ForegroundColor Yellow
    Write-Host "==========================================================" -ForegroundColor Green
} finally {
    # Desliga MySQL temporario
    if ($mysqlProcess -and -not $mysqlProcess.HasExited) {
        if (Test-Path $adminCnf) {
            & $MysqlAdminExe --defaults-file=$adminCnf shutdown 2>$null
        } else {
            & $MysqlAdminExe -u root -h 127.0.0.1 -P $dbPort shutdown 2>$null
        }
        $mysqlProcess.WaitForExit(10000)
        if (-not $mysqlProcess.HasExited) {
            Stop-Process -Id $mysqlProcess.Id -Force
        }
    }
}
