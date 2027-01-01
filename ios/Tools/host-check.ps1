param([Parameter(Mandatory)][string]$Engine, [string]$Steam = 'D:\SteamLibrary\steamapps\common\WITCH ON THE HOLY NIGHT')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
New-Item -ItemType Directory -Force build/host,.local | Out-Null
$files = Get-ChildItem ../runtime/*.cpp,../runtime/vm/*.cpp
$files | ForEach-Object -Parallel {
    clang++ -std=c++17 -O1 -ffp-contract=off -c $_.FullName -o "build/host/$($_.BaseName).o"
    if ($LASTEXITCODE) { throw "Failed to compile $_" }
} -ThrottleLimit 6
clang++ -std=c++17 -I../runtime -static -shared -o build/runtime.dll Sources/Engine/Progress.cpp (Get-ChildItem build/host/*.o).FullName '-Wl,--export-all-symbols'
if ($LASTEXITCODE) { exit $LASTEXITCODE }
python Tools/check_runtime.py build/runtime.dll $Engine
if ($LASTEXITCODE) { exit $LASTEXITCODE }
clang -O2 -c Sources/Engine/Vendor/stb_vorbis.c -o build/host/vorbis.obj
if ($LASTEXITCODE) { exit $LASTEXITCODE }
clang++ -std=c++17 -O2 -ISources/Engine/include -I../runtime Tools/media-check.cpp Sources/Engine/Media.cpp build/host/asset_codecs.o build/host/vorbis.obj -o build/media-check.exe
if ($LASTEXITCODE) { exit $LASTEXITCODE }
& .\build\media-check.exe $Engine $Steam
exit $LASTEXITCODE
