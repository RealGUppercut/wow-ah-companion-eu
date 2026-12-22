# Installs WoW AH Companion (EU) and keeps its prices current.
#   -Repo you/repo      your GitHub repository (needed the first time)
#   -AddOns "C:\...\Interface\AddOns"   use this folder instead of searching
#   -Sync               download once and exit (what the scheduled task runs)
#   -Uninstall          remove the scheduled task
param([string]$Repo, [string]$AddOns, [switch]$Sync, [switch]$Uninstall,
      [string]$BaseUrl, [string]$HomeDir = (Join-Path $env:LOCALAPPDATA 'WowAhCompanionEU'))

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$Task = 'WoW AH Companion EU prices'
$ConfigFile = Join-Path $HomeDir 'config.json'
$LogFile = Join-Path $HomeDir 'updater.log'

function Log($text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $text
    Write-Host $line
    if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 200KB) { Remove-Item $LogFile }
    Add-Content -Path $LogFile -Value $line
}

function Find-AddOns {
    $roots = @()
    foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft', 'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft') {
        $p = (Get-ItemProperty $key -ErrorAction SilentlyContinue).InstallPath
        if ($p) { $roots += $p; $roots += Split-Path $p.TrimEnd('\') }
    }
    foreach ($d in Get-PSDrive -PSProvider FileSystem) {
        foreach ($s in 'Program Files (x86)\World of Warcraft', 'Program Files\World of Warcraft', 'World of Warcraft', 'Games\World of Warcraft') {
            $roots += $d.Root + $s
        }
    }
    foreach ($r in $roots) {
        $p = Join-Path $r '_forever_'
        if (Test-Path $p) { return Join-Path $p 'Interface\AddOns' }
    }
}

# Downloads every file whose content differs from the manifest. Nothing is replaced until all downloads check out.
function Sync-Addon($base, $addonsDir) {
    $dest = Join-Path $addonsDir 'WowAhCompanionEU'
    $tmp = Join-Path $HomeDir 'download'
    New-Item -ItemType Directory -Force $dest, $tmp | Out-Null
    $manifest = Invoke-RestMethod "$base/manifest.json" -UseBasicParsing -TimeoutSec 30
    $changed = @()
    foreach ($f in $manifest.files.PSObject.Properties) {
        if ($f.Name -notmatch '^\w+\.(lua|toc)$') { throw "Unexpected file name in manifest: $($f.Name)" }
        $target = Join-Path $dest $f.Name
        if ((Test-Path $target) -and (Get-FileHash $target -Algorithm SHA256).Hash -eq $f.Value) { continue }
        $part = Join-Path $tmp $f.Name
        Invoke-WebRequest "$base/addon/$($f.Name)" -OutFile $part -UseBasicParsing -TimeoutSec 120
        if ((Get-FileHash $part -Algorithm SHA256).Hash -ne $f.Value) {
            Log "$($f.Name) is mid-update on GitHub, trying again next time"
            return
        }
        $changed += $f.Name
    }
    foreach ($name in $changed) { Move-Item (Join-Path $tmp $name) (Join-Path $dest $name) -Force }
    if ($changed) { Log "Updated: $($changed -join ', ')" }
}

New-Item -ItemType Directory -Force $HomeDir | Out-Null
if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction SilentlyContinue
    Log 'Scheduled task removed. Delete the WowAhCompanionEU folder in Interface\AddOns to remove the addon.'
    return
}

if (Test-Path $ConfigFile) {
    $saved = Get-Content $ConfigFile -Raw | ConvertFrom-Json
    if (-not $Repo) { $Repo = $saved.Repo }
    if (-not $AddOns) { $AddOns = $saved.AddOns }
}
if (-not $AddOns) { $AddOns = Find-AddOns }
if (-not $Repo) { throw 'Add -Repo with your GitHub repository, for example -Repo yourname/wow-ah-companion-eu' }
if (-not $AddOns) { throw 'WoW Forever was not found. Add -AddOns "X:\World of Warcraft\_forever_\Interface\AddOns"' }
if (-not $BaseUrl) { $BaseUrl = "https://raw.githubusercontent.com/$Repo/data" }

if ($Sync) {
    try { Sync-Addon $BaseUrl $AddOns } catch { Log "Update failed: $($_.Exception.Message)"; exit 1 }
    exit 0
}

Sync-Addon $BaseUrl $AddOns
@{ Repo = $Repo; AddOns = $AddOns } | ConvertTo-Json | Set-Content $ConfigFile -Encoding UTF8
$script = Join-Path $HomeDir 'install.ps1'
Invoke-WebRequest "https://raw.githubusercontent.com/$Repo/main/updater/install.ps1" -OutFile $script -UseBasicParsing
# wscript starts PowerShell without a window, so nothing flashes over the game.
$vbs = Join-Path $HomeDir 'sync.vbs'
Set-Content $vbs "CreateObject(""WScript.Shell"").Run ""powershell.exe -NoProfile -ExecutionPolicy Bypass -File """"$script"""" -Sync"", 0, True" -Encoding Unicode
$action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$vbs`""
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 4)
Register-ScheduledTask -TaskName $Task -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
Log "Installed to $AddOns\WowAhCompanionEU. Prices are checked every 5 minutes."
if (Test-Path (Join-Path $AddOns 'WowAhCompanion')) {
    Write-Warning 'The original US WowAhCompanion is also installed. Disable or delete it: the two clash.'
}
Write-Host 'Restart WoW if it is running, then type /wowah in game.'
