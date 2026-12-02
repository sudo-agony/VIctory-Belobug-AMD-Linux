# Sets up VIctory on Windows: build tools, the source, a build, and a launcher. Run it again to update.
# Installs no game files: it asks where your own copy's executable is.
#   install.cmd [-Exe <path of your own copy's executable>]
# Needs winget (Windows 10 1809 or newer), about 10 GB of disk and an hour on the first run.
param([string]$Exe)
$ErrorActionPreference = 'Stop'

# The release pipeline pins these to the commit it was built from (scripts/package-installer.sh).
$SourceUrl = 'https://github.com/4G0NYY/VIctory-Belobug-AMD-Linux'
$SourceRef = 'belobug-linux'

$Root = Join-Path $env:LOCALAPPDATA 'victory'
$Src = Join-Path $Root 'src'

function Say($text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Fail($text) { Write-Host "error: $text" -ForegroundColor Red; exit 1 }
function Ask($text) { (Read-Host "$text [Y/n]") -notmatch '^[Nn]' }
# winget and rustup change PATH for new windows only.
function Update-Path {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
        [Environment]::GetEnvironmentVariable('Path', 'User')
}
function Invoke-Checked {
    & $args[0] $args[1..($args.Count - 1)]
    if ($LASTEXITCODE -ne 0) { Fail "$($args -join ' ') exited with $LASTEXITCODE" }
}

Add-Type -Namespace Victory -Name Cpu -MemberDefinition `
    '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint feature);'
if (-not [Environment]::Is64BitOperatingSystem) { Fail 'VIctory runs on 64-bit Windows only' }
# 40 is PF_AVX2_INSTRUCTIONS_AVAILABLE.
if (-not [Victory.Cpu]::IsProcessorFeaturePresent(40)) { Fail 'this CPU has no AVX2, which VIctory needs' }
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Fail 'winget is missing: install "App Installer" from the Microsoft Store, then run this again'
}

function Select-Exe {
    $launcher = Join-Path $Root 'play.cmd'
    if (-not $Exe -and (Test-Path $launcher) -and (Test-Path (Join-Path $Src 'victory.toml'))) {
        $kept = (Select-String -Path $launcher -Pattern '^set "exe=(.*)"$').Matches.Groups[1].Value
        if ($kept -and (Test-Path $kept) -and (Ask "Keep using ${kept}?")) { return $kept }
    }
    if (-not $Exe) {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Title = "Your copy's executable"
        $dialog.Filter = 'Executables (*.exe)|*.exe'
        if ($dialog.ShowDialog() -eq 'OK') { $Exe = $dialog.FileName }
    }
    if (-not $Exe) { $Exe = Read-Host "Path of your own copy's executable (.exe)" }
    if (-not (Test-Path $Exe -PathType Leaf)) { Fail "no such file: $Exe" }
    $Exe = (Resolve-Path $Exe).Path
    # victory.toml holds the path as a TOML literal string, which cannot contain a quote.
    if ($Exe.Contains("'")) { Fail "the path may not contain a ' (rename the folder)" }
    $Exe
}

function Install-Winget($id, $extra) {
    Invoke-Checked winget install --exact --id $id --source winget --accept-package-agreements `
        --accept-source-agreements @extra
}

Write-Host @"
This sets up VIctory, a compatibility layer, in ${Home_}:
  1. Git, rustup and the Visual Studio 2022 Build Tools (C++ and the Windows SDK) through winget, if missing
  2. VIctory's source ($SourceUrl, $SourceRef)
  3. victory.exe, built here
  4. a launcher: VIctory in the Start menu
It installs no game files: you need your own copy.
You need a Direct3D 12 GPU with shader model 6.6 and mesh shaders.
"@
if (-not (Ask 'Continue?')) { exit 0 }

$Exe = Select-Exe

Say 'build tools'
Update-Path
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Install-Winget Git.Git @() }
if (-not (Get-Command rustup -ErrorAction SilentlyContinue)) { Install-Winget Rustlang.Rustup @() }
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$haveMsvc = (Test-Path $vswhere) -and
    (& $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
if (-not $haveMsvc) {
    Install-Winget Microsoft.VisualStudio.2022.BuildTools @('--override',
        '--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
}
Update-Path

Say 'source'
if (-not (Test-Path (Join-Path $Src '.git'))) {
    New-Item -ItemType Directory -Force $Root | Out-Null
    Invoke-Checked git clone $SourceUrl $Src
}
Invoke-Checked git -C $Src fetch --tags origin
$commit = git -C $Src rev-parse --verify -q "origin/$SourceRef^{commit}"
if (-not $commit) { $commit = git -C $Src rev-parse --verify "$SourceRef^{commit}" }
if (-not $commit) { Fail "$SourceRef is not in $SourceUrl" }
Invoke-Checked git -C $Src checkout --detach $commit

Say 'victory.exe'
Push-Location $Src
try {
    Invoke-Checked rustup toolchain install
    Invoke-Checked cargo build --locked --profile diag -p victory --features diagnostics }
finally { Pop-Location }

Say 'settings and launcher'
@"
# Written by scripts\install.ps1. Cache and saves: %LOCALAPPDATA%\victory.
[paths]
game_dir = '$(Split-Path $Exe -Parent)'
test_titles = []
"@ | Set-Content -Encoding ASCII (Join-Path $Src 'victory.toml')
$launcher = Join-Path $Root 'play.cmd'
@"
@echo off
rem Written by VIctory's install.ps1. Takes play.ps1's -Safe, -RayTracing and -Build.
set "exe=$Exe"
powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\scripts\play.ps1" -Exe "%exe%" %*
pause
"@ | Set-Content -Encoding ASCII $launcher
$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'VIctory.lnk'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($startMenu)
$shortcut.TargetPath = $launcher
$shortcut.WorkingDirectory = $Src
$shortcut.Save()

Say 'done'
Write-Host "Start it from the Start menu (VIctory) or with $launcher"
