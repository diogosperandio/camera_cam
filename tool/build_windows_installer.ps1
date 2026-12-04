# Gera o instalador do Windows a partir do build Release já compilado.
# Pré-requisito: o bundle já contém portable.txt e open_sd_viewer_updater.exe
# (o workflow de release e tool/test_update.ps1 cuidam disso).
#
# Uso: powershell -File tool/build_windows_installer.ps1 -Version 1.2.3 [-Tag v1.2.3]
#      [-Bundle build\windows\x64\runner\Release] [-OutputDir dist]
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Tag = "v$Version",
    [string]$Bundle = 'build\windows\x64\runner\Release',
    [string]$OutputDir = 'dist'
)
$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path "$PSScriptRoot\..").Path
$bundlePath = (Resolve-Path $Bundle).Path
foreach ($required in @('open_sd_viewer.exe', 'open_sd_viewer_updater.exe', 'portable.txt')) {
    if (-not (Test-Path (Join-Path $bundlePath $required))) {
        throw "Arquivo ausente no bundle: $required ($bundlePath)"
    }
}

function Find-Iscc {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($dir in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, "$env:LOCALAPPDATA\Programs")) {
        if (-not $dir) { continue }
        $candidate = Join-Path $dir 'Inno Setup 6\ISCC.exe'
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}

$iscc = Find-Iscc
if (-not $iscc) {
    if (Get-Command choco -ErrorAction SilentlyContinue) {
        Write-Host 'Inno Setup não encontrado; instalando com choco...'
        choco install innosetup -y --no-progress | Out-Host
        $iscc = Find-Iscc
    }
}
if (-not $iscc) {
    throw 'Inno Setup 6 não encontrado. Instale de https://jrsoftware.org/isinfo.php ou com: winget install JRSoftware.InnoSetup'
}

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$outputPath = (Resolve-Path $OutputDir).Path
$baseName = "open_sd_viewer-$Tag-windows-x64-setup"

& $iscc /Q `
    "/DAppVersion=$Version" `
    "/DSourceDir=$bundlePath" `
    "/DRepoRoot=$repoRoot" `
    "/DOutputDir=$outputPath" `
    "/DOutputBaseFilename=$baseName" `
    (Join-Path $repoRoot 'installer\windows\open_sd_viewer.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC falhou com código $LASTEXITCODE" }

$setup = Join-Path $outputPath "$baseName.exe"
$hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
"$hash  $baseName.exe" | Out-File -Encoding ascii "$setup.sha256"
Write-Host "Instalador gerado: $setup"
Write-Output $setup
