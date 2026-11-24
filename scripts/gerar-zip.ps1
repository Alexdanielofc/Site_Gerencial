Add-Type -AssemblyName System.IO.Compression.FileSystem
$source = "C:\DEV\Projetos\pessoal\Site_Gerencial\dist\SiteGerencial"
$zip = "C:\DEV\Projetos\pessoal\Site_Gerencial\dist\SiteGerencial.zip"

if (Test-Path $zip) {
    Remove-Item -Force $zip
}

Write-Host "Criando $zip a partir de $source..." -ForegroundColor Cyan
[System.IO.Compression.ZipFile]::CreateFromDirectory($source, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

$item = Get-Item $zip
$sizeMB = [math]::Round($item.Length / 1MB, 2)
Write-Host "ZIP criado com sucesso! Tamanho: $sizeMB MB ($($item.Length) bytes)" -ForegroundColor Green
