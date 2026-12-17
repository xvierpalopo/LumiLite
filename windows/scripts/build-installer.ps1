<#
.SYNOPSIS
  Builds windows\dist\LumiLite-Setup.exe: tests, framework-dependent win-x64 publish, then Inno Setup.

.EXAMPLE
  pwsh windows\scripts\build-installer.ps1
  pwsh windows\scripts\build-installer.ps1 -Version 1.2.3 -SkipTests

.NOTES
  Needs the .NET 9 SDK and Inno Setup 6.1+ (iscc.exe). If iscc is not found it tries winget, then choco.
  Run from any folder; paths are resolved from this script's location.
#>
[CmdletBinding()]
param(
    [string]$Version = '1.0.0',
    [string]$InformationalVersion = '',
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$windowsDir = Split-Path -Parent $PSScriptRoot
$appProj    = Join-Path $windowsDir 'LumiLite.App\LumiLite.App.csproj'
$testProj   = Join-Path $windowsDir 'LumiLite.Tests\LumiLite.Tests.csproj'
$issFile    = Join-Path $windowsDir 'installer\LumiLite.iss'
$publishDir = Join-Path $windowsDir 'publish\LumiLite-win-x64'
$distDir    = Join-Path $windowsDir 'dist'
if (-not $InformationalVersion) { $InformationalVersion = $Version }
if ($Version -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { throw "Version must be numeric (e.g. 1.2.3), got '$Version'." }

function Invoke-Checked([string]$what, [scriptblock]$cmd) {
    & $cmd
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit code $LASTEXITCODE)." }
}

# 1. The Windows App SDK version, runtime minimum hex, and CrashGuard must stay consistent across csproj, Program.cs, CrashGuard.cs and LumiLite.iss.
$sdkVersion = (Select-Xml -Path $appProj -XPath "//PackageReference[@Include='Microsoft.WindowsAppSDK']").Node.Version
$sdkParts = $sdkVersion -split '\.'
$sdkMajorMinor = $sdkParts[0..1] -join '.'
$issRaw = Get-Content $issFile -Raw
$programFile = Join-Path $windowsDir 'LumiLite.App\Program.cs'
$programRaw = Get-Content $programFile -Raw
$crashGuardFile = Join-Path $windowsDir 'LumiLite.App\Diagnostics\CrashGuard.cs'

$issMajorMinor = [regex]::Match($issRaw, '#define WinAppSdkMajorMinor "([^"]+)"').Groups[1].Value
$programMajorMinor = [regex]::Match($programRaw, 'WindowsAppSdkLabel = "([^"]+)"').Groups[1].Value
if ($sdkMajorMinor -ne $issMajorMinor -or $sdkMajorMinor -ne $programMajorMinor) {
    throw "Windows App SDK mismatch: csproj $sdkVersion, LumiLite.iss $issMajorMinor, Program.cs $programMajorMinor."
}

$expectedMajorMinorHex = ('0x{0:X4}{1:X4}' -f [uint16]$sdkParts[0], [uint16]$sdkParts[1])
$programMajorMinorHex = [regex]::Match($programRaw, 'WindowsAppSdkMajorMinor\s*=\s*(0x[0-9A-Fa-f]+)').Groups[1].Value
if (-not $programMajorMinorHex -or ([uint32]$programMajorMinorHex -ne [uint32]$expectedMajorMinorHex)) {
    throw "Program.cs WindowsAppSdkMajorMinor mismatch: expected $expectedMajorMinorHex for $sdkMajorMinor, got '$programMajorMinorHex'."
}

$issMinVersion = [regex]::Match($issRaw, '#define WinAppRuntimeMinVersion "([^"]+)"').Groups[1].Value
if ($issMinVersion -notmatch '^(\d+)\.(\d+)\.(\d+)\.(\d+)$') {
    throw "Invalid WinAppRuntimeMinVersion in LumiLite.iss: '$issMinVersion'."
}
$expectedMinHex = ('0x{0:X4}{1:X4}{2:X4}{3:X4}' -f [uint16]$Matches[1], [uint16]$Matches[2], [uint16]$Matches[3], [uint16]$Matches[4])
$programMinHex = [regex]::Match($programRaw, 'MinRuntimeVersion\s*=\s*(0x[0-9A-Fa-f]+)').Groups[1].Value
if (-not $programMinHex -or ([uint64]$programMinHex -ne [uint64]$expectedMinHex)) {
    throw "Program.cs MinRuntimeVersion mismatch: expected $expectedMinHex (from LumiLite.iss $issMinVersion), got '$programMinHex'."
}

if (-not (Test-Path $crashGuardFile)) {
    throw "Missing required startup crash guard: $crashGuardFile"
}
if ($programRaw -notmatch 'CrashGuard\.Install\(') {
    throw "Program.cs must invoke CrashGuard.Install() before bootstrapping WinUI."
}
$crashGuardRaw = Get-Content $crashGuardFile -Raw
$issRuntimeUrl = [regex]::Match($issRaw, '#define WinAppRuntimeUrl "([^"]+)"').Groups[1].Value
$crashGuardRuntimeUrl = [regex]::Match($crashGuardRaw, 'WindowsAppRuntimeUrl\s*=\s*"([^"]+)"').Groups[1].Value
if (-not $crashGuardRuntimeUrl -or $crashGuardRuntimeUrl -ne $issRuntimeUrl) {
    throw "CrashGuard.cs WindowsAppRuntimeUrl mismatch: expected '$issRuntimeUrl', got '$crashGuardRuntimeUrl'."
}

Write-Host "Windows App SDK $sdkVersion (runtime $sdkMajorMinor, min $issMinVersion / $expectedMinHex, CrashGuard OK) - consistent across csproj, Program.cs, CrashGuard.cs and LumiLite.iss"

# 2. Tests
if (-not $SkipTests) {
    Invoke-Checked 'dotnet test' { dotnet test $testProj --configuration Release }
}

# 3. Framework-dependent publish (no single-file: WinUI needs its .pri/.xbf and native DLLs as loose files).
if (Test-Path $publishDir) { Remove-Item $publishDir -Recurse -Force }
Invoke-Checked 'dotnet publish' {
    dotnet publish $appProj --configuration Release -r win-x64 -p:Platform=x64 `
        --self-contained false -p:WindowsAppSDKSelfContained=false -p:PublishSingleFile=false `
        -p:Version=$Version -p:InformationalVersion=$InformationalVersion -o $publishDir
}
foreach ($required in 'LumiLite.exe', 'LumiLite.dll', '*.pri', 'Microsoft.WindowsAppRuntime.Bootstrap.dll', 'Assets\AppIcon.ico') {
    if (-not (Test-Path (Join-Path $publishDir $required))) { throw "Publish output is missing $required." }
}
$payload = (Get-ChildItem $publishDir -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("Publish payload: {0:N1} MB in {1}" -f ($payload / 1MB), $publishDir)

# 4. Inno Setup compiler
function Find-Iscc {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($dir in "${env:ProgramFiles(x86)}\Inno Setup 6", "$env:ProgramFiles\Inno Setup 6", "$env:LOCALAPPDATA\Programs\Inno Setup 6") {
        $candidate = Join-Path $dir 'ISCC.exe'
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}
$iscc = Find-Iscc
if (-not $iscc) {
    Write-Host 'iscc not found; installing Inno Setup 6...'
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id JRSoftware.InnoSetup --exact --silent --accept-package-agreements --accept-source-agreements | Out-Host
    }
    if (-not (Find-Iscc) -and (Get-Command choco -ErrorAction SilentlyContinue)) {
        choco install innosetup --yes --no-progress | Out-Host
    }
    $iscc = Find-Iscc
    if (-not $iscc) { throw 'Inno Setup 6 (iscc.exe) is required: https://jrsoftware.org/isdl.php' }
}
Write-Host "Using $iscc"

# 5. Installer
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
Invoke-Checked 'iscc' { & $iscc "/DAppVersion=$Version" "/DPublishDir=$publishDir" "/DOutputDir=$distDir" $issFile }

$setup = Join-Path $distDir 'LumiLite-Setup.exe'
if (-not (Test-Path $setup)) { throw "Installer not produced: $setup" }
$hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
"$hash  LumiLite-Setup.exe" | Set-Content -Encoding ascii "$setup.sha256"
Write-Host ("LumiLite-Setup.exe: {0:N1} MB  sha256 {1}" -f ((Get-Item $setup).Length / 1MB), $hash)
