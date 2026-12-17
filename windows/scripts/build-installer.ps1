<#
.SYNOPSIS
  Builds windows\dist\LumiLite-Setup.exe: tests, self-contained win-x64 publish, then Inno Setup.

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

# 1. Pre-flight checks: Windows App SDK label, CrashGuard.cs, and no legacy bootstrap/WPF WebView2 references.
$sdkVersion = (Select-Xml -Path $appProj -XPath "//PackageReference[@Include='Microsoft.WindowsAppSDK']").Node.Version
$sdkParts = $sdkVersion -split '\.'
$sdkMajorMinor = $sdkParts[0..1] -join '.'
$programFile = Join-Path $windowsDir 'LumiLite.App\Program.cs'
$programRaw = Get-Content $programFile -Raw
$crashGuardFile = Join-Path $windowsDir 'LumiLite.App\Diagnostics\CrashGuard.cs'
$webSyncFile = Join-Path $windowsDir 'LumiLite.App\Sync\EphemeralWebSyncWindow.cs'

$programMajorMinor = [regex]::Match($programRaw, 'WindowsAppSdkLabel = "([^"]+)"').Groups[1].Value
if ($sdkMajorMinor -ne $programMajorMinor) {
    throw "Windows App SDK mismatch: csproj $sdkVersion, Program.cs $programMajorMinor."
}

if (-not (Test-Path $crashGuardFile)) {
    throw "Missing required startup crash guard: $crashGuardFile"
}
if ($programRaw -notmatch 'CrashGuard\.Install\(') {
    throw "Program.cs must invoke CrashGuard.Install() before starting WinUI."
}
if ($programRaw -match 'Bootstrap\.TryInitialize') {
    throw "Program.cs must not call Bootstrap.TryInitialize in self-contained mode."
}
if ((Test-Path $webSyncFile) -and ((Get-Content $webSyncFile -Raw) -match 'WebView2RuntimeNotFoundException')) {
    throw "EphemeralWebSyncWindow.cs must not reference WebView2RuntimeNotFoundException."
}

Write-Host "Windows App SDK $sdkVersion (self-contained, CrashGuard.cs OK)"

# 2. Tests
if (-not $SkipTests) {
    Invoke-Checked 'dotnet test' { dotnet test $testProj --configuration Release }
}

# 3. Self-contained win-x64 publish (no single-file: WinUI needs PRI files, .xbf and native DLLs as loose files).
if (Test-Path $publishDir) { Remove-Item $publishDir -Recurse -Force }
Invoke-Checked 'dotnet publish' {
    dotnet publish $appProj --configuration Release -r win-x64 -p:Platform=x64 `
        --self-contained true -p:WindowsAppSDKSelfContained=true `
        -p:PublishSingleFile=false -p:PublishTrimmed=false `
        -p:Version=$Version -p:InformationalVersion=$InformationalVersion -o $publishDir
}
$appPriDest = Join-Path $publishDir 'LumiLite.pri'
if (-not (Test-Path $appPriDest)) {
    $appPriCandidate = Join-Path $windowsDir 'LumiLite.App\bin\x64\Release\net9.0-windows10.0.19041.0\win-x64\LumiLite.pri'
    $appPriSource = $null
    if (Test-Path $appPriCandidate) {
        $appPriSource = $appPriCandidate
    } else {
        $binDir = Join-Path $windowsDir 'LumiLite.App\bin'
        if (Test-Path $binDir) {
            $foundPri = Get-ChildItem -Path $binDir -Recurse -Filter 'LumiLite.pri' -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTimeUtc -Descending |
                Select-Object -First 1
            if ($foundPri) { $appPriSource = $foundPri.FullName }
        }
    }
    if ($appPriSource) {
        Copy-Item -Path $appPriSource -Destination $appPriDest -Force
        Write-Host "Copied LumiLite.pri from $appPriSource to $appPriDest"
    }
}
foreach ($required in 'LumiLite.exe', 'LumiLite.dll', 'LumiLite.pri', 'Microsoft.UI.pri', 'Microsoft.UI.Xaml.Controls.pri', 'Microsoft.WindowsAppRuntime.pri', 'Microsoft.WindowsAppRuntime.dll', 'Assets\AppIcon.ico') {
    if (-not (Test-Path (Join-Path $publishDir $required))) {
        if ($required -like '*.pri') {
            $pubPri = @(Get-ChildItem -Path $publishDir -Recurse -Filter '*.pri' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
            $binDir = Join-Path $windowsDir 'LumiLite.App\bin'
            $binPri = @(Get-ChildItem -Path $binDir -Recurse -Filter '*.pri' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
            Write-Host ("PRI files in {0}: {1}" -f $publishDir, ($(if ($pubPri.Count) { $pubPri -join ', ' } else { '(none)' })))
            Write-Host ("PRI files in {0}: {1}" -f $binDir, ($(if ($binPri.Count) { $binPri -join ', ' } else { '(none)' })))
        }
        throw "Publish output is missing $required."
    }
}
$payload = (Get-ChildItem $publishDir -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("Publish payload (self-contained): {0:N1} MB in {1}" -f ($payload / 1MB), $publishDir)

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
