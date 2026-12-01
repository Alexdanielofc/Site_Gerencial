[CmdletBinding()]
param(
    [string]$DestinationDir = '',
    [string]$ShortcutName = 'Site Gerencial.lnk',
    [string]$StopShortcutName = 'Desligar servidor.lnk',
    [string]$ProjectDir = ''
)

$ErrorActionPreference = 'Stop'

if (-not $ProjectDir) {
    $ProjectDir = (Resolve-Path "$PSScriptRoot\..").Path
} else {
    $ProjectDir = $ProjectDir.Trim('"', "'").TrimEnd('\', '/')
    $ProjectDir = [System.IO.Path]::GetFullPath($ProjectDir)
}

if (-not $DestinationDir) {
    $DestinationDir = [System.Environment]::GetFolderPath('Desktop')
}

if (-not (Test-Path -LiteralPath $DestinationDir)) {
    New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
}

$iconPath = Join-Path $ProjectDir 'public\icons\site-gerencial.ico'
$stopIconPath = Join-Path $ProjectDir 'public\icons\desligar-servidor.ico'

if ((-not (Test-Path -LiteralPath $iconPath)) -or (-not (Test-Path -LiteralPath $stopIconPath))) {
    $genScript = Join-Path $PSScriptRoot 'gerar-icone.ps1'
    if (Test-Path -LiteralPath $genScript) {
        & $genScript -ProjectDir $ProjectDir
    }
}

$wscript = New-Object -ComObject WScript.Shell

# 1. Atalho principal: Site Gerencial (iniciar.bat)
$shortcutPath = Join-Path $DestinationDir $ShortcutName
$iniciarBat = Join-Path $ProjectDir 'iniciar.bat'

$shortcut = $wscript.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $iniciarBat
$shortcut.Arguments = ''
$shortcut.WorkingDirectory = $ProjectDir
if (Test-Path -LiteralPath $iconPath) {
    $shortcut.IconLocation = "$iconPath, 0"
}
$shortcut.Description = 'Site Gerencial - Iniciar Sistema'
$shortcut.Save()

Write-Host "[SUCESSO] Atalho principal criado!" -ForegroundColor Green
Write-Host "  - Arquivo: $shortcutPath"
Write-Host "  - Destino: $($shortcut.TargetPath)"
Write-Host "  - Icone:   $($shortcut.IconLocation)"

# 2. Atalho secundario: Desligar servidor (parar.bat) com simbolo vermelho
$stopShortcutPath = Join-Path $DestinationDir $StopShortcutName
$pararBat = Join-Path $ProjectDir 'parar.bat'

$stopShortcut = $wscript.CreateShortcut($stopShortcutPath)
$stopShortcut.TargetPath = $pararBat
$stopShortcut.Arguments = ''
$stopShortcut.WorkingDirectory = $ProjectDir
if (Test-Path -LiteralPath $stopIconPath) {
    $stopShortcut.IconLocation = "$stopIconPath, 0"
}
$stopShortcut.Description = 'Site Gerencial - Desligar Servidor e Banco de Dados'
$stopShortcut.Save()

Write-Host ""
Write-Host "[SUCESSO] Atalho de desligamento criado!" -ForegroundColor Green
Write-Host "  - Arquivo: $stopShortcutPath"
Write-Host "  - Destino: $($stopShortcut.TargetPath)"
Write-Host "  - Icone:   $($stopShortcut.IconLocation)"
