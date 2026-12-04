$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot
try {
    $Bundle = 'build\windows\x64\runner\Release'
    $InstallDir = 'build\update-test\open_sd_viewer'
    $Helper = 'open_sd_viewer_updater.exe'

    flutter build windows --release `
        --dart-define=GITHUB_REPO=diogosperandio/camera_cam
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    dart pub get --directory tool/updater
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    dart compile exe tool/updater/bin/updater.dart -o "$Bundle\$Helper"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Set-Content -Path "$Bundle\portable.txt" -Encoding utf8 -Value `
        'Instalação portátil do OpenSD Viewer. Não apague: permite a atualização automática.'

    if ($InstallDir -notlike 'build\update-test\*') {
        throw "Destino de teste inseguro: $InstallDir"
    }
    if (Test-Path $InstallDir) {
        Remove-Item -Recurse -Force $InstallDir
    }
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Copy-Item -Recurse -Force "$Bundle\*" $InstallDir

    $env:OPEN_SD_VIEWER_PRETEND_VERSION = '0.0.0'
    & "$InstallDir\open_sd_viewer.exe"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Remove-Item Env:OPEN_SD_VIEWER_PRETEND_VERSION `
        -ErrorAction SilentlyContinue
    Pop-Location
}
