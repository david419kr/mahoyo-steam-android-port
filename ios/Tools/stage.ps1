param(
    [string]$Steam = 'D:\SteamLibrary\steamapps\common\WITCH ON THE HOLY NIGHT',
    [string]$Meta = (Join-Path $PSScriptRoot '..\..\.local\windows\probe-profile\engine\meta'),
    [string]$Destination = '.local\Game'
)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
if (!(Test-Path -LiteralPath "$Destination\engine\.steam-ready")) {
    New-Item -ItemType Directory -Force build | Out-Null
    clang++ -std=c++17 -O2 -I../runtime Tools/lenzu.cpp ../runtime/asset_codecs.cpp -o build/lenzu.exe
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    python Tools/prepare.py $Steam $Meta $Destination
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
Write-Output (Resolve-Path -LiteralPath $Destination).Path
