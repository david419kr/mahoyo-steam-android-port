param([int]$BuildNumber = 1)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$env:Path = [Environment]::GetEnvironmentVariable('Path','User') + ';' + $env:Path
if (!$env:SDKROOT) { $env:SDKROOT = [Environment]::GetEnvironmentVariable('SDKROOT','User') }
$env:CARGO_TARGET_DIR = "$PWD\build\rust"
$env:IPHONEOS_DEPLOYMENT_TARGET = '17.0'
$llvm = "$env:LOCALAPPDATA\Programs\LLVM\bin"
$env:CC_aarch64_apple_ios = "$llvm\clang.exe"
$env:CXX_aarch64_apple_ios = "$llvm\clang++.exe"
$env:AR_aarch64_apple_ios = "$llvm\llvm-ar.exe"
$sdk = "$env:APPDATA\xcross\swift-sdks\xcross-darwin.artifactbundle\Developer\Platforms\iPhoneOS.platform\Developer\SDKs\iPhoneOS.sdk"
$env:CFLAGS_aarch64_apple_ios = "-isysroot $sdk -target arm64-apple-ios17.0"
$windowsSDK = $env:SDKROOT
try {
    $env:SDKROOT = $sdk
    cargo build --manifest-path Steam/Cargo.toml --locked --release --target aarch64-apple-ios -j 8
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
} finally { $env:SDKROOT = $windowsSDK }
Set-Location ..
xcross swift build --target-platform iphone --configuration release --ipa
if ($LASTEXITCODE) { exit $LASTEXITCODE }
python ios/Tools/package.py $BuildNumber
exit $LASTEXITCODE
